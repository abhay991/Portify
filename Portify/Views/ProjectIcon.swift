import SwiftUI

/// A project's coloured tile, with a symbol picked from its name.
struct ProjectIcon: View {
    let project: Project
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size / 4, style: .continuous)
            .fill(LinearGradient(colors: iconGradient, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: iconName)
                    .font(.system(size: size * 0.45, weight: .medium))
                    .foregroundStyle(.white)
            }
            .saturation(project.isEnabled ? 1 : 0)
            .opacity(project.isEnabled ? 1 : 0.6)
            .accessibilityHidden(true)
    }

    private var iconName: String {
        let name = project.name.lowercased()
        if name.contains("map") || name.contains("geo") || name.contains("location") {
            return "map.fill"
        } else if name.contains("api") || name.contains("server") || name.contains("backend") {
            return "server.rack"
        } else if name.contains("web") || name.contains("site") || name.contains("page") {
            return "globe"
        } else if name.contains("app") || name.contains("mobile") {
            return "apps.iphone"
        } else if name.contains("dashboard") || name.contains("admin") || name.contains("panel") {
            return "gauge.with.dots.needle.bottom.50percent"
        } else if name.contains("shop") || name.contains("store") || name.contains("commerce") {
            return "cart.fill"
        } else if name.contains("chat") || name.contains("message") {
            return "bubble.left.and.bubble.right.fill"
        } else if name.contains("mail") || name.contains("email") {
            return "envelope.fill"
        } else if name.contains("blog") || name.contains("post") || name.contains("cms") {
            return "doc.richtext.fill"
        } else if name.contains("doc") || name.contains("wiki") {
            return "book.fill"
        } else if name.contains("test") || name.contains("staging") || name.contains("dev") {
            return "hammer.fill"
        } else if name.contains("db") || name.contains("database") || name.contains("sql") {
            return "cylinder.fill"
        } else {
            return "app.fill"
        }
    }

    private var iconGradient: [Color] {
        let name = project.name.lowercased()
        if name.contains("map") || name.contains("geo") {
            return [Color(red: 0.2, green: 0.7, blue: 0.4), Color(red: 0.1, green: 0.5, blue: 0.3)]
        } else if name.contains("api") || name.contains("server") {
            return [Color(red: 0.6, green: 0.4, blue: 0.9), Color(red: 0.4, green: 0.2, blue: 0.7)]
        } else if name.contains("web") || name.contains("site") {
            return [Color(red: 0.2, green: 0.5, blue: 0.9), Color(red: 0.1, green: 0.3, blue: 0.7)]
        } else if name.contains("dashboard") || name.contains("admin") {
            return [Color(red: 0.9, green: 0.5, blue: 0.2), Color(red: 0.8, green: 0.3, blue: 0.1)]
        } else if name.contains("test") || name.contains("staging") {
            return [Color(red: 0.9, green: 0.7, blue: 0.2), Color(red: 0.8, green: 0.5, blue: 0.1)]
        } else {
            return [Color(red: 0.3, green: 0.5, blue: 0.9), Color(red: 0.2, green: 0.3, blue: 0.8)]
        }
    }
}
