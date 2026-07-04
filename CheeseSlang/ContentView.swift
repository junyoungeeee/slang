import SwiftUI

struct ContentView: View {
    @State private var simulation = CheeseSimulation()

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.99, green: 0.96, blue: 0.89),
                                    Color(red: 0.98, green: 0.90, blue: 0.78)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            CheeseMetalView(simulation: simulation)
                .ignoresSafeArea()

            VStack {
                Text("푸딩슬랑이")
                    .font(.system(.title2, design: .rounded, weight: .heavy))
                    .foregroundStyle(Color.cheeseBrown)
                    .padding(.top, 8)

                Spacer()

                Button {
                    simulation.reset()
                } label: {
                    Label("원래대로", systemImage: "arrow.counterclockwise")
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.cheeseBrown)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(.white.opacity(0.55), in: Capsule())
                }
                .padding(.bottom, 12)
            }
        }
        .statusBarHidden()
    }
}

extension Color {
    static let cheeseBrown = Color(red: 0.48, green: 0.31, blue: 0.18)
}

#Preview {
    ContentView()
}
