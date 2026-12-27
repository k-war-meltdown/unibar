/// Decides when macOS's menu bar has to be invisible although macOS holds it out.
///
/// Every app tells macOS for itself whether its menu bar hides. Some never take on the user's choice, for example games and apps
/// made for iPad, and then the bar stays out as long as they are in front. No app is named here: only what the bar does counts.
public struct TopBarKeeper: Equatable, Sendable {
    /// What can be seen at one moment.
    public struct Look: Equatable, Sendable {
        public var isOut: Bool              // the bar is on a display, visible or not
        public var pointerIsInBar: Bool
        public var panelHangs: Bool          // a menu or panel that came since then hangs from the top
        public init(isOut: Bool = false, pointerIsInBar: Bool = false, panelHangs: Bool = false) {
            self.isOut = isOut
            self.pointerIsInBar = pointerIsInBar
            self.panelHangs = panelHangs
        }
    }

    /// After a change of the app in front the bar is covered before it can slide in. A new app needs longer to decide.
    static let settling = 3.0, settlingWhenNew = 20.0
    /// The keyboard can bring the bar out for a moment, too. A bar that stays longer is held out by the app.
    static let patience = 5.0

    public private(set) var isHiding = false
    private var settlesUntil = 0.0
    private var isHeld = false
    /// The app in front has shown that it holds the bar out. It is remembered while the app takes the bar away for a moment.
    private var isKnown = false
    private var isAsked = false
    private var outSince: Double?

    public init() {}

    /// False while a look now and then is enough.
    public var needsQuickLooks: Bool { isHiding || isAsked || outSince != nil }

    /// A bar that is in use at this moment stays.
    public mutating func start(now: Double, _ look: Look) {
        self = TopBarKeeper()
        isAsked = look.isOut && (look.pointerIsInBar || look.panelHangs)
        appChanged(now: now, isNew: false)
    }

    public mutating func appChanged(now: Double, isNew: Bool) {
        settlesUntil = now + (isNew ? Self.settlingWhenNew : Self.settling)
        (isHeld, isKnown, outSince) = (false, false, nil)
        isHiding = !isAsked
    }

    /// macOS may bring the bar out again on another desktop. A new app keeps the rest of its longer time.
    public mutating func desktopChanged(now: Double) {
        settlesUntil = max(settlesUntil, now + Self.settling)
        isHiding = !isAsked
    }

    /// The pointer touched the top edge with Option held.
    public mutating func edgeTouched() {
        isAsked = true
        isHiding = false
    }

    public mutating func step(now: Double, _ look: Look) {
        // A panel keeps a bar that can be seen. It never calls a hidden one: it can be any menu near the top of a window.
        if look.panelHangs { isAsked = isAsked || look.isOut && !isHiding } else if !look.pointerIsInBar { isAsked = false }
        if !look.isOut {
            (isHeld, outSince) = (isKnown, nil)
        } else if isAsked {
            outSince = nil
        } else {
            let since = outSince ?? now
            outSince = since
            if now < settlesUntil || now - since >= Self.patience { isHeld = true }
            if isHeld && now >= settlesUntil { isKnown = true }         // earlier it can be the bar of the last app, still sliding away
        }
        isHiding = !isAsked && (isHeld || now < settlesUntil)
    }
}
