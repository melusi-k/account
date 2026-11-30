import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "Your commitments",
                systemImage: "checklist",
                description: Text("The commitments you record will appear here.")
            )
            .navigationTitle(AccountAppMetadata.productName)
        }
    }
}

#Preview {
    ContentView()
}
