import AppKit
import ApplicationServices

/// Values are only retained in-process for detecting changes. Never send
/// editable contents, AX identifiers or secure labels to a model.
struct ControlIdentity: Equatable, Sendable {
    let pid: pid_t
    let role: String
    let label: String
    let frame: CGRect
    var identifier = ""
    var subrole = ""
    var enabled = true
    var canPress = false
    var canSetValue = false
    var state: String?

    var secure: Bool { [role, subrole].contains { $0.localizedCaseInsensitiveContains("secure") || $0.localizedCaseInsensitiveContains("password") } }
    var isField: Bool { ["AXTextField", "AXTextArea", "AXSearchField"].contains(role) }
    var isToggle: Bool { ["AXCheckBox", "AXRadioButton", "AXSwitch"].contains(role) }
    /// The red button of a window. The app that owns the window asks about unsaved work by itself.
    var closesWindow: Bool { role == "AXButton" && subrole == kAXCloseButtonSubrole }
    var operable: Bool {
        guard enabled, !secure, !label.isEmpty, !frame.isEmpty else { return false }
        if isField { return canSetValue && state != nil }
        return canPress && (isToggle || ["AXButton", "AXTab", "AXLink", "AXDisclosureTriangle"].contains(role))
    }

    var publicName: String {
        guard !secure else { return "" }
        let title = label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(title.prefix(120))
    }

    var publicLabel: String {
        guard !secure else { return "" }
        let status = isToggle ? (state == "1" ? " [on]" : state == "0" ? " [off]" : "") : ""
        return "\(role) \(publicName)\(status)"
    }

    func unchanged(_ now: Self, tolerance: CGFloat = 1) -> Bool {
        guard !secure, !now.secure, enabled, now.enabled, pid == now.pid,
            role == now.role, subrole == now.subrole, identifier == now.identifier,
            label == now.label, state == now.state, canPress == now.canPress, canSetValue == now.canSetValue,
            !frame.isEmpty, !now.frame.isEmpty
        else { return false }
        return abs(frame.minX - now.frame.minX) <= tolerance && abs(frame.minY - now.frame.minY) <= tolerance
            && abs(frame.width - now.frame.width) <= tolerance && abs(frame.height - now.frame.height) <= tolerance
    }

    /// A delivery receipt alone cannot establish what happened to a switch.
    func toggleReceipt(_ now: Self) -> String? {
        guard isToggle, let state, ["0", "1"].contains(state),
            let value = now.state, ["0", "1"].contains(value)
        else { return nil }
        var comparable = now
        comparable.state = state
        guard unchanged(comparable) else { return nil }
        let change = value == state ? "unchanged" : "changed"
        return "Control state read back as \(value == "1" ? "on" : "off") (\(change))."
    }
}

enum AXRead {
    static func attr(_ ref: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(ref, key as CFString, &value) == .success ? value : nil
    }
    static func node(_ ref: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = attr(ref, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let child = value as! AXUIElement
        AXUIElementSetMessagingTimeout(child, 0.045)
        return child
    }
    static func string(_ ref: AXUIElement, _ key: String) -> String {
        (attr(ref, key) as? String) ?? ""
    }
    static func role(_ ref: AXUIElement) -> String { role(string(ref, kAXRoleAttribute), of: ref) }
    static func role(_ said: String, of ref: AXUIElement) -> String {
        // Together: a page can change between two reads.
        guard said == "AXIncrementor", let list = attrs(ref, [kAXValueAttribute, "AXNumberOfCharacters"]) else { return said }
        return holdsText(value: list[0], characters: list[1]) ? "AXTextField" : said
    }
    /// Chrome calls a number box a stepper, like the parts of a date, but the box is a field: it has characters, or an empty text as its value.
    /// A part of a date has none, and a number as its value even when it is empty. The arrows of an app do not count characters.
    static func holdsText(value: Any, characters: Any) -> Bool { (characters as? Int).map { $0 > 0 || value is String } ?? false }
    /// What a field holds. The value of a number box is a rounded number: its characters are asked for.
    static func text(_ ref: AXUIElement) -> String? {
        #if os(macOS)
            // Twice: the text can get shorter between the two reads.
            for _ in 0..<2 {
                guard attr(ref, kAXValueAttribute) is NSNumber, let count = attr(ref, kAXNumberOfCharactersAttribute) as? Int else { break }
                var range = CFRange(location: 0, length: count), text: CFTypeRef?
                if let all = AXValueCreate(.cfRange, &range),
                    AXUIElementCopyParameterizedAttributeValue(ref, kAXStringForRangeParameterizedAttribute as CFString, all, &text) == .success
                {
                    return text as? String
                }
            }
        #endif
        return attr(ref, kAXValueAttribute) as? String
    }
    /// Several attributes in one round trip to the app: the trips are what takes time. One without a value holds an error, not
    /// always the one it gives alone.
    static func attrs(_ ref: AXUIElement, _ keys: [String]) -> [Any]? {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(ref, keys as CFArray, [], &values) == .success, let list = values as? [Any], list.count == keys.count
        else { return nil }
        return list
    }
    static func rect(_ ref: AXUIElement) -> CGRect? {
        attrs(ref, [kAXPositionAttribute, kAXSizeAttribute]).flatMap { rect($0[0] as CFTypeRef, $0[1] as CFTypeRef) }
    }
    private static func rect(_ pos: CFTypeRef, _ sz: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(sz) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &point), AXValueGetValue(sz as! AXValue, .cgSize, &size),
            point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite,
            size.width > 0, size.height > 0
        else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func pid(_ ref: AXUIElement) -> pid_t? {
        var owner: pid_t = -1
        return AXUIElementGetPid(ref, &owner) == .success && owner > 0 ? owner : nil
    }
    /// A text view (TextEdit's page) has no such attribute: it is not disabled. No answer at all counts as disabled.
    static func enabled(_ answer: AXError, _ value: CFTypeRef?) -> Bool {
        value as? Bool ?? [.attributeUnsupported, .noValue].contains(answer)
    }
    static func read(_ ref: AXUIElement, forBackground: Bool = false) -> ControlIdentity? {
        AXUIElementSetMessagingTimeout(ref, AXTarget.timeout)
        let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute]
        let keys = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute, kAXIdentifierAttribute]
        guard let owner = pid(ref), let list = attrs(ref, keys + names), let frame = rect(list[2] as CFTypeRef, list[3] as CFTypeRef) else { return nil }
        func string(_ i: Int) -> String { list[i] as? String ?? "" }
        let role = role(string(0), of: ref), subrole = string(1)
        guard !role.isEmpty else { return nil }
        let sensitive = (role + subrole).lowercased()
        let secure = sensitive.contains("secure") || sensitive.contains("password")
        let label = (keys.count..<list.count).lazy.map { string($0).trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
        var on = list[4] as? Bool
        if on == nil {
            // Alone, it says why it has no value.
            var value: CFTypeRef?
            on = enabled(AXUIElementCopyAttributeValue(ref, kAXEnabledAttribute as CFString, &value), value)
        }
        var control = ControlIdentity(
            pid: owner, role: role, label: secure ? "" : label, frame: frame,
            identifier: string(5), subrole: subrole, enabled: on ?? false)
        guard !secure else { return control }
        if control.isToggle {
            control.state = (attr(ref, kAXValueAttribute) as? NSNumber)?.stringValue
        }
        guard forBackground else { return control }
        if control.isField {
            var settable = DarwinBoolean(false)
            control.canSetValue = AXUIElementIsAttributeSettable(ref, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
            control.state = text(ref)
        } else {
            var actions: CFArray?
            if AXUIElementCopyActionNames(ref, &actions) == .success {
                control.canPress = (actions as? [String])?.contains(kAXPressAction) == true
            }
        }
        return control
    }
}

/// A snapshot of the topmost control, not a search inside the formerly active app.
/// A different app can cover the old coordinates while a confirmation is open.
struct ClickWitness: @unchecked Sendable {
    let ref: AXUIElement
    let identity: ControlIdentity
    let point: CGPoint

    static func capture(_ point: CGPoint, pid: pid_t? = nil) -> Self? {
        if let pid {
            guard let element = AXTarget.element(at: point, pid: pid), element.pid == pid, element.actionable,
                let id = AXRead.read(element.ref, forBackground: true), id.pid == pid, id.frame.contains(point)
            else { return nil }
            return Self(ref: element.ref, identity: id, point: point)
        }
        var hit: AXUIElement?
        let root = AXUIElementCreateSystemWide()
        guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success,
            var node = hit
        else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.055
        for _ in 0..<5 {
            AXUIElementSetMessagingTimeout(node, 0.04)
            let role = AXRead.role(node)
            if [
                "AXButton", "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox", "AXLink", "AXRadioButton",
                "AXCheckBox", "AXSwitch", "AXTab", "AXMenuItem", "AXPopUpButton", "AXDisclosureTriangle",
            ].contains(role) {
                guard let identity = AXRead.read(node), identity.frame.contains(point),
                    identity.pid != ProcessInfo.processInfo.processIdentifier
                else { return nil }
                return Self(ref: node, identity: identity, point: point)
            }
            guard !["AXApplication", "AXWindow", "AXWebArea"].contains(role),
                ProcessInfo.processInfo.systemUptime < deadline,
                let parent = AXRead.node(node, kAXParentAttribute)
            else { break }
            node = parent
        }
        return nil
    }

    func validate(at actual: CGPoint) async throws {
        guard hypot(point.x - actual.x, point.y - actual.y) <= 2 else { throw InputError("The pointer moved. Inspect the new screen.") }
        let current = await Task.detached(priority: .userInitiated) { Self.capture(actual) }.value
        try Task.checkCancellation()
        guard let current, CFEqual(ref, current.ref), identity.unchanged(current.identity) else {
            throw InputError("Control changed or disappeared. Nothing clicked. Check the current screen.")
        }
    }
}

/// Resolve and bind on the same frame grid the executor uses. A correction is valid
/// only if the rounded destination still hits the exact element in the same app.
struct NativeClick: Sendable {
    let resolution: AXTarget.Resolution?
    let witness: ClickWitness?
    let correction: (x: Int, y: Int)?
    let blocked: Bool

    /// Chrome answers a first question about a place from memory, which can be the map under a bar of icons: the next answer is right.
    private static func again(_ point: CGPoint, _ pid: pid_t?) -> ClickWitness? {
        usleep(50_000)
        return ClickWitness.capture(point, pid: pid)
    }

    static func prepare(at point: CGPoint, label: String, frame: Frame, pid: pid_t?, correct: Bool) -> Self {
        let result = correct ? AXTarget.resolve(point: point, described: label, pid: pid) : nil
        let rejected = Self(resolution: result, witness: nil, correction: nil, blocked: true)
        if let element = result?.element, element.isSecure || !element.enabled && element.actionable { return rejected }
        if let result, result.kind == .snapped {
            guard let element = result.element, let grid = frame.grid(element.center) else { return rejected }
            let destination = frame.point(Double(grid.x), Double(grid.y))
            let number = AXTarget.number(in: label), byNumber = number != nil && number == AXTarget.number(in: element.name)
            let byIcon = result.under.map { AXTarget.pickIcon(label, instead: $0, among: [element], at: point) != nil } ?? false
            guard let bound = ClickWitness.capture(destination, pid: pid) ?? again(destination, pid) else {
                // A table cell is not one of the controls a witness follows: the hit test decides.
                guard byNumber, element.role == "AXCell", let there = AXTarget.element(at: destination, pid: pid), CFEqual(there.ref, element.ref)
                else { return rejected }
                return Self(resolution: result, witness: nil, correction: grid, blocked: false)
            }
            guard CFEqual(bound.ref, element.ref), bound.identity.pid == element.pid, !bound.identity.secure,
                bound.identity.enabled, byNumber || byIcon || AXTarget.exactLabel(label, bound.identity.label)
            else { return rejected }
            return Self(resolution: result, witness: bound, correction: grid, blocked: false)
        }
        let bound = ClickWitness.capture(point, pid: pid)
        if let result, result.kind == .confirmed, let element = result.element, let bound,
            !CFEqual(bound.ref, element.ref)
        {
            return rejected
        }
        if result?.kind == .ambiguous { return rejected }
        if bound?.conflicts(with: label) == true { return rejected }
        return Self(resolution: result, witness: bound, correction: nil, blocked: false)
    }
}
