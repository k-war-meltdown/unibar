/// Names that must be the same in the app, the rescue helper and the plist files.
enum AppIdentity {
    static let app = "app.unibar.UniBar"
    static let rescuePlist = "app.unibar.rescue.plist"
    /// The rescue helper tells with this notice which emergency keys work now.
    static let emergencyKeys = "app.unibar.rescue.keys"
}
