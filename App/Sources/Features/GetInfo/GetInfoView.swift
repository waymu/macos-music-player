import PlayerCore
import SwiftUI

// PLACEHOLDER — lead session.

struct GetInfoView: View {
    let trackID: Track.ID
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack { Text("Get Info"); Button("Done") { dismiss() } }.padding().frame(width: 420, height: 300)
    }
}
