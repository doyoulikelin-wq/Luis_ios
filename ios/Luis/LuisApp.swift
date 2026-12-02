import SwiftUI

@main
struct LuisApp: App {
    @StateObject private var site = LocalSite()

    var body: some Scene {
        WindowGroup {
            Group {
                if let home = site.home {
                    DaoWebView(home: home)
                } else if let error = site.failure {
                    VStack(spacing: 16) {
                        Text(error).multilineTextAlignment(.center)
                        Button("重试") { site.start() }
                    }.padding()
                } else {
                    ProgressView("正在打开问道")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.97, green: 0.96, blue: 0.93))
            .onAppear { site.start() }
        }
    }
}
