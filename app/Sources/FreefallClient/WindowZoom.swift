import AppKit
import FreefallCore

/// Read only window geometry and the native close control. No window titles
/// or Accessibility text are included in the result.
struct ZoomWindow {
    let id: UInt32
    let pid: pid_t
    let name: String
    let bounds: CGRect

    static func visible() -> [ZoomWindow]? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        return list.compactMap { w in
            guard w[kCGWindowLayer as String] as? Int == 0,
                  let id = w[kCGWindowNumber as String] as? UInt32,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let name = w[kCGWindowOwnerName as String] as? String, !name.isEmpty,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary),
                  r.width >= 70, r.height >= 40, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return ZoomWindow(id: id, pid: pid, name: name, bounds: r)
        }
    }

    static func matches(_ request: String, in windows: [ZoomWindow]) -> [ZoomWindow] {
        let words = request.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
        let candidates = windows.filter { window in
            let name = window.name.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }.joined(separator: " ")
            return name.count >= 2 && " \(words) ".contains(" \(name) ")
        }
        return candidates.filter { w in
            !candidates.contains { $0.name.count > w.name.count && $0.name.localizedCaseInsensitiveContains(w.name) }
        }
    }

    /// Use the center of the native control only if the system hit test
    /// identifies that exact button. An occluding window must not receive input.
    func closeButton() -> CGRect? {
        let app = AXNode.application(pid: pid)
        AXUIElementSetMessagingTimeout(app.element, 0.3)
        for window in app.windows {
            guard let r = window.frame, abs(r.minX - bounds.minX) < 3, abs(r.minY - bounds.minY) < 3,
                  abs(r.width - bounds.width) < 3, abs(r.height - bounds.height) < 3,
                  let button = window.node(kAXCloseButtonAttribute), button.enabled,
                  let rect = button.frame, bounds.contains(rect),
                  let hit = AXNode.systemWide.element(at: CGPoint(x: rect.midX, y: rect.midY)),
                  hit.pid == pid, CFEqual(hit.element, button.element) else { continue }
            return rect
        }
        return nil
    }

    func region(_ layout: OverviewLayout) -> [Int]? {
        guard let tile = layout.tiles.first(where: { $0.display.contains(bounds.midX, bounds.midY) }) else { return nil }
        let d = tile.display, r = tile.rect
        let box = bounds.insetBy(dx: -12, dy: -12)
        let sx = r.width / d.widthPt, sy = r.height / d.heightPt
        let rect = CGRect(x: r.minX + (box.minX - d.x) * sx, y: r.minY + (box.minY - d.y) * sy,
                          width: box.width * sx, height: box.height * sy).integral.intersection(r)
        guard !rect.isEmpty else { return nil }
        return [Int(rect.minX), Int(rect.minY), Int(rect.width), Int(rect.height)]
    }

    static func query(_ q: AXQuery, layout: OverviewLayout) -> AXResult {
        var reply = AXResult(queryID: q.query_id, app: nil, elements: [], frame: [layout.width, layout.height])
        reply.zoom_status = "unavailable"
        guard layout.matches(Displays.all()) else { return reply }
        if let id = q.zoom_check {
            guard let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]],
                  !list.isEmpty else { return reply }
            reply.zoom_status = list.contains { $0[kCGWindowNumber as String] as? UInt32 == id } ? "present" : "closed"
            return reply
        }
        guard let task = q.zoom_request, let list = visible() else { return reply }
        let windows = matches(task, in: list)
        guard windows.count == 1, let window = windows.first, let rect = window.region(layout) else {
            reply.zoom_status = windows.isEmpty ? "missing" : "ambiguous"
            return reply
        }
        reply.zoom_status = "found"
        reply.zoom_id = window.id
        reply.app = window.name
        reply.windows = [rect]
        if let button = window.closeButton(), let p = layout.mapping.toShot(button.midX, button.midY) {
            reply.zoom_close = [p.x, p.y]
        }
        return reply
    }

    static func closeFailure(_ id: UInt32, command: Command, mapping: Mapping?) -> String? {
        guard case let .click(x, y, .left, 1) = command else { return "invalid_close_target" }
        guard let mapping, !mapping.tiles.isEmpty else { return "no_frame_mapping" }
        guard let windows = visible() else { return "window_list_unavailable" }
        guard let window = windows.first(where: { $0.id == id }) else { return "window_not_visible" }
        guard let rect = window.closeButton() else { return "close_button_unverified" }
        let p = mapping.toGlobal(Double(x), Double(y))
        return rect.contains(CGPoint(x: p.x, y: p.y)) ? nil : "close_target_changed"
    }
}
