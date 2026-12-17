import asyncio
import json
from io import BytesIO

import pytest
from PIL import Image

from brain_host import as_brain_host
from freefall.config import Config
from freefall.providers.fake import FakeProvider
from freefall.server.session import Session, HEADER
from test_adaptive_zoom import payload
from test_auto_zoom import desktop


def jpeg(color):
    buf = BytesIO()
    Image.new("RGB", (2560, 781), color).save(buf, "JPEG")
    return buf.getvalue()


async def replay(mode, *, reply='click 900 480\ndone "Closed"\n', approved=True, verified=True,
                 fresh=True, found=True, click_error=None):
    s = Session(Config(provider="ollama:fixture", decider="fake", app_response_timeout_s=0.1))
    s.local = False
    s.mode, s.modes, s.consent = mode, {mode}, True
    s.capabilities = {"overview.window", "overview.detail", "ax.query", "draw"}
    s.displays = desktop().meta["overview"]
    s.media(HEADER.pack(1, 0.5, 1) + jpeg("white"))
    calls = []

    async def request(key, kind, timeout, **data):
        if kind == "ax.query":
            if "zoom_check" in data:
                assert data["zoom_check"] == 123
                calls.append("verify")
                return {"zoom_status": "closed" if verified else "present"}
            assert "activity monitor" in data["zoom_request"].lower()
            calls.append("lookup")
            return dict(zoom_status="found" if found else "ambiguous", frame=[2560, 781], zoom_id=123, app="Activity Monitor",
                        windows=[[880, 460, 300, 200]], zoom_close=[900, 480])
        if kind == "confirm.request":
            calls.append("confirm")
            return approved
        assert kind == "computer.commands", kind
        cmd = data["cmds"][0]
        calls.append(cmd["line"])
        if cmd.get("detail"):
            assert cmd["line"] == "inspect 880 460 300 200"
            return dict(ok=True, observed=payload((900, 600)) if fresh else {})
        if cmd["line"].startswith("click"):
            assert cmd["close_window"] == 123
            if click_error:
                return dict(ok=False, error=click_error)
            s.media(HEADER.pack(1, 1.5, 2) + jpeg("blue"))
        return dict(ok=True)

    s.request = request
    model = FakeProvider(script=[reply])
    b = s.brain(model=model, planning=True)
    b.cfg.replan_check = False
    result = await b.run("Describe all seven screens and then close the Activity Monitor.")
    return result, calls, model.calls


@pytest.fixture(autouse=True)
def mac(monkeypatch):
    as_brain_host(monkeypatch, "macos")


def test_guide_zoom_before_first_answer():
    result, calls, turns = asyncio.run(replay("guide", reply='answer "Here"\npoint 900 480 "Close"\n'))
    assert result.status == "done"
    assert calls[:2] == ["lookup", "inspect 880 460 300 200"]
    assert turns[0]["images"] == 2 and "fresh close-up" in turns[0]["messages"][1].content
    assert "confirm" not in calls and "verify" not in calls


def test_drive_close():
    result, calls, turns = asyncio.run(replay("drive"))
    assert result.status == "done", (result.error, result.summary, calls)
    assert calls[:5] == ["lookup", "inspect 880 460 300 200", "confirm", "click 900 480", "verify"]
    assert turns[0]["images"] == 2
    assert "Verified" in result.summary


@pytest.mark.parametrize("options", [dict(approved=False), dict(fresh=False), dict(found=False),
                                     dict(reply="click 123 123\n"), dict(reply="press cmd+w\n")])
def test_refuses_unsafe_close(options):
    result, calls, _ = asyncio.run(replay("drive", **options))
    assert result.status != "done"
    assert not any(c.startswith(("click", "press")) for c in calls)


def test_still_present():
    result, calls, _ = asyncio.run(replay("drive", verified=False))
    assert result.status != "done"
    assert calls.count("click 900 480") == 1 and calls.count("verify") == 4


def test_numbered_monitor_without_zoom_keyword():
    from freefall.server.window_zoom import monitor_region

    assert monitor_region("Read the label on monitor 4", desktop()) == (4, "inspect 781 391 694 390")
    assert monitor_region("Compare monitors 2 and 3", desktop()) is None


@pytest.mark.parametrize("task", ["Do not close Activity Monitor", "Close the tab in Activity Monitor",
                                  "How close to the edge is Activity Monitor?"])
def test_not_a_window_close(task):
    from freefall.server.window_zoom import WindowPlan

    reply = dict(zoom_status="found", frame=[2560, 781], zoom_id=123, app="Activity Monitor",
                 windows=[[880, 460, 300, 200]], zoom_close=[900, 480])
    assert not WindowPlan.read(reply, desktop(), task).closing


@pytest.mark.parametrize("approved,expected", [(True, "client=acknowledged"), (False, "confirmation=not_approved"),
                                               (None, "confirmation=no_reply")])
def test_click_progress(capsys, approved, expected):
    asyncio.run(replay("drive", approved=approved))
    trace = capsys.readouterr().err
    assert "target=validated_close" in trace and "safety=confirm" in trace and expected in trace
    assert ("client=sending_click" in trace) == (approved is True)
    assert "Activity Monitor" not in trace


@pytest.mark.parametrize("error,expected", [("close_button_unverified", "close_button_unverified"),
                                            ("stale_target: private text", "stale_target"),
                                            ("private text", "other_error")])
def test_click_error_categories(capsys, error, expected):
    result, calls, _ = asyncio.run(replay("drive", click_error=error))
    trace = capsys.readouterr().err
    assert "client=" + expected in trace and "private text" not in trace
    assert "verify" not in calls and result.status != "done"


@pytest.mark.parametrize("reason", ["countdown_expired", "state_changed", "declined", "no_overlay", "private text"])
def test_prompt_diagnostics_never_grant_approval(capsys, reason):
    async def run():
        s = Session(Config(provider="ollama:fixture", decider="fake"))
        s.mode = "drive"
        future = s.pending["test"] = asyncio.get_running_loop().create_future()
        await s.receive(json.dumps(dict(type="confirm.reply", data=dict(
            confirm_id="test", approved=False, resolution=reason))))
        assert future.result() is False

    asyncio.run(run())
    trace = capsys.readouterr().err
    assert ("prompt=" + reason in trace) == (reason != "private text")
