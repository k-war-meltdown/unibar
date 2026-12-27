/// Which buttons of the Dock part react to the pointer.
public enum HoverRule {
    /// Open apps stay as they are. Next to buttons with names nothing can grow, so closed apps are lifted instead.
    public static func effect(_ chosen: HoverEffect, isOpen: Bool, rowHasNames: Bool) -> HoverEffect {
        if isOpen { return .none }
        return chosen == .magnify && rowHasNames ? .lift : chosen
    }
}
