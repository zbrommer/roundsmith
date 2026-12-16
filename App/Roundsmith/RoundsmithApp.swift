import SwiftUI

@main
struct RoundsmithApp: App {
    @State private var services = AppServices()

    var body: some Scene {
        WindowGroup {
            TemplateListView(services: services)
        }
    }
}
