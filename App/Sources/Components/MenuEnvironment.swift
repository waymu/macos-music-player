import PlayerCore
import SwiftUI

/// A batch tag edit to present (UI spec B13): Edit Album Info…, Rename Artist…, Rename Genre….
enum TagEditRequest: Identifiable, Hashable {
    case album(Album.ID)
    case artist(String)
    case genre(String)

    var id: Self { self }
}

/// Asks the enclosing view to present a batch tag edit (installed by ``SwiftUICore/View/tagEditing(_:onComplete:)``).
struct TagEditAction {
    var perform: (TagEditRequest) -> Void = { _ in }
    var isAvailable = false

    func callAsFunction(_ request: TagEditRequest) {
        perform(request)
    }
}

extension EnvironmentValues {
    @Entry var requestTagEdit = TagEditAction()
}

extension View {
    /// Re-injects everything song and container menus need: the app's models and the trash/tag-edit actions.
    ///
    /// Use it on menu content built for `Table`/`List` rows (`.contextMenu(forSelectionType:)`): like table
    /// cells, that content can be rendered where environment objects aren't available, and reading a missing
    /// `@Environment(Model.self)` traps. Read `app` (and the actions) at the table or list level, where the
    /// environment is reliable, and pass them in here.
    func menuEnvironment(_ app: AppModel, trash: TrashAction? = nil, tagEdit: TagEditAction? = nil) -> some View {
        environment(app)
            .environment(app.library)
            .environment(app.playlists)
            .environment(app.player)
            .environment(app.navigator)
            .environment(app.settings)
            .environment(\.artworkProvider, app.artwork)
            .transformEnvironment(\.requestTrash) { if let trash { $0 = trash } }
            .transformEnvironment(\.requestTagEdit) { if let tagEdit { $0 = tagEdit } }
    }
}
