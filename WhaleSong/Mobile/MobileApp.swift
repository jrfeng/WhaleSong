#if os(iOS)
import AVFAudio
import SwiftData
import SwiftUI

@main
struct WhaleSongMobileApp: App {
    private let container: ModelContainer
    @State private var player: PlayerController
    @State private var importer: MobileLibraryImporter

    init() {
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let configuration = StoreLocation.configuration(schema: schema)
        let container = (try? ModelContainer(for: schema, configurations: [configuration]))
            ?? (try! ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
            ))
        self.container = container

        let context = container.mainContext
        let controller = PlayerController(context: context)
        controller.restoreLastSession()
        _player = State(initialValue: controller)
        _importer = State(initialValue: MobileLibraryImporter(context: context))
    }

    var body: some Scene {
        WindowGroup {
            MobileRootView()
                .modelContainer(container)
                .environment(player)
                .environment(importer)
                .task {
                    let session = AVAudioSession.sharedInstance()
                    try? session.setCategory(.playback, mode: .default)
                    try? session.setActive(true)
                }
        }
    }
}
#endif
