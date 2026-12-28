import SwiftUI
import UIKit

/// Temporary: the plainest possible app, with none of WeatherFast's code, to see whether iOS itself
/// drops the Back button's name. Launch with "-kind swiftui" or "-kind uikit".
@main
struct BarSample: App {
    var body: some Scene {
        WindowGroup {
            if UserDefaults.standard.string(forKey: "kind") == "uikit" { Plain().ignoresSafeArea() } else { Stack() }
        }
    }
}

struct Stack: View {
    var body: some View {
        NavigationStack {
            List { NavigationLink("Open") { Text("Inside").navigationTitle("Second").toolbar { star } } }
                .navigationTitle("First")
        }
    }
    var star: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { Button { } label: { Label("Favorite", systemImage: "star") } }
    }
}

struct Plain: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        let first = UIViewController(), second = UIViewController()
        first.title = "First"; first.view.backgroundColor = .systemBackground
        second.title = "Second"; second.view.backgroundColor = .systemBackground
        second.navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Favorite", image: UIImage(systemName: "star"), target: nil, action: nil)
        let nav = UINavigationController(rootViewController: first)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { nav.pushViewController(second, animated: false) }
        return nav
    }
    func updateUIViewController(_ c: UINavigationController, context: Context) {}
}
