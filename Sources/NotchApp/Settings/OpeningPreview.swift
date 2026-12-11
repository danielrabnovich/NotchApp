import AppKit
import ImageIO
import SwiftUI

/// Settings › General's live picture: this Mac's wallpaper, a menu bar, the notch, and a pointer
/// that opens it the way the settings below say: resting for the hover delay, or clicking. It
/// plays over and again while the page is open, and starts over when a setting changes.
struct OpeningPreview: View {
    @EnvironmentObject private var s: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wallpaper: NSImage?
    @State private var open = false
    @State private var pointer = CGPoint(x: 0.72, y: 0.82)
    @State private var pressing = false
    @State private var waiting = false

    static let height: CGFloat = 176

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .top) {
                // The menu bar, faintly.
                Rectangle().fill(.black.opacity(0.28)).frame(height: 16)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 10) {
                            Image(systemName: "apple.logo").font(.system(size: 9))
                            Text("Finder").font(.system(size: 9, weight: .bold))
                            Text("File  Edit  View").font(.system(size: 9))
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.leading, 12)
                    }
                notch
                    .frame(width: open ? min(330, w - 60) : 116, height: open ? 118 : 17)
                    .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78), value: open)
                cursor
                    .position(x: pointer.x * w, y: pointer.y * h)
            }
            .frame(width: w, height: h)
            // Behind, at the frame's own size: filled, a wallpaper is bigger than the frame and
            // would widen the stack, pushing the notch off its centre.
            .background { backdrop.frame(width: w, height: h).clipped() }
        }
        .frame(height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            Text(caption)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(.black.opacity(0.35)))
                .padding(10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: the notch opens \(s.openMode == .hover ? "when the pointer rests on it" : "when it's clicked")")
        .task { wallpaper = await Self.loadWallpaper() }
        .task(id: "\(s.openMode.rawValue)-\(s.hoverDelay)-\(reduceMotion)") { await play() }
    }

    private var caption: String {
        s.openMode == .hover ? "Rest the pointer \(String(format: "%.2g", s.hoverDelay)) s, it opens" : "Click, it opens"
    }

    @ViewBuilder private var backdrop: some View {
        if let wallpaper {
            Image(nsImage: wallpaper).resizable().aspectRatio(contentMode: .fill).overlay(Color.black.opacity(0.12))
        } else {
            LinearGradient(colors: [Color(red: 0.23, green: 0.29, blue: 0.36), Color(red: 0.16, green: 0.2, blue: 0.26)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private var notch: some View {
        NotchShape(topRadius: open ? 10 : 5, bottomRadius: open ? 20 : 7)
            .fill(.black)
            .shadow(color: .black.opacity(open ? 0.45 : 0), radius: 12, y: 6)
            .overlay {
                if open {
                    HStack(spacing: 8) {
                        card { Text(Date.now, format: .dateTime.hour().minute()).font(.system(size: 20, weight: .semibold)).monospacedDigit() }
                        card { VStack(alignment: .leading, spacing: 4) { bar(0.8); bar(0.5) } }
                        card {
                            Circle().trim(from: 0, to: 0.72).stroke(Color.green, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .rotationEffect(.degrees(-90)).frame(width: 30, height: 30)
                                .background(Circle().stroke(.white.opacity(0.15), lineWidth: 4))
                        }
                    }
                    .padding(.horizontal, 22).padding(.top, 24).padding(.bottom, 12)
                    .transition(.opacity)
                }
            }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08))
            .overlay(content().foregroundStyle(.white))
    }

    private func bar(_ width: CGFloat) -> some View {
        Capsule().fill(.white.opacity(0.35)).frame(width: 60 * width, height: 6)
    }

    private var cursor: some View {
        ZStack {
            if waiting {
                // The hover delay, running out around the pointer.
                Circle().stroke(.white.opacity(0.8), lineWidth: 2).frame(width: 22, height: 22)
                    .transition(.scale.combined(with: .opacity))
            }
            if pressing {
                Circle().fill(Color.accentColor.opacity(0.45)).frame(width: 26, height: 26)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
            }
            Image(systemName: "cursorarrow")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 1.5)
                .scaleEffect(pressing ? 0.85 : 1)
                .offset(x: 5, y: 8)
        }
    }

    // MARK: Playing

    /// Pointer in, open as set, a moment, pointer away and closed; again.
    private func play() async {
        open = false
        if reduceMotion { open = true; pointer = CGPoint(x: 0.56, y: 0.05); return }
        let away = CGPoint(x: 0.74, y: 0.84), onIt = CGPoint(x: 0.54, y: 0.05)
        while !Task.isCancelled {
            pointer = away
            guard await pause(0.7) else { return }
            withAnimation(.easeInOut(duration: 0.75)) { pointer = onIt }
            guard await pause(0.8) else { return }
            if s.openMode == .hover {
                withAnimation(.easeOut(duration: 0.12)) { waiting = true }
                guard await pause(max(0.12, s.hoverDelay)) else { return }
                withAnimation(.easeIn(duration: 0.12)) { waiting = false }
            } else {
                guard await pause(0.35) else { return }
                withAnimation(.easeOut(duration: 0.1)) { pressing = true }
                guard await pause(0.16) else { return }
                withAnimation(.easeIn(duration: 0.2)) { pressing = false }
            }
            open = true
            guard await pause(2.0) else { return }
            withAnimation(.easeInOut(duration: 0.6)) { pointer = away }
            guard await pause(0.35) else { return }
            open = false
            guard await pause(1.1) else { return }
        }
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }

    /// This Mac's wallpaper, small: the preview's backdrop.
    private static func loadWallpaper() async -> NSImage? {
        guard let screen = NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        return await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 900,
                    kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }.value
    }
}

/// Hover or Click, as two pictures to pick from.
struct OpenModeTiles: View {
    @Binding var selection: AppSettings.OpenMode

    var body: some View {
        HStack(spacing: 12) {
            tile(.hover, title: "Hover", detail: "Opens when the pointer rests on it") {
                ZStack(alignment: .topLeading) {
                    NotchShape(topRadius: 4, bottomRadius: 8).fill(.black).frame(width: 52, height: 16)
                        .overlay(NotchShape(topRadius: 4, bottomRadius: 8).stroke(.white.opacity(0.18)))
                    Image(systemName: "cursorarrow").font(.system(size: 13)).offset(x: 30, y: 9)
                }
            }
            tile(.click, title: "Click", detail: "Stays out of the way until clicked") {
                ZStack(alignment: .topLeading) {
                    NotchShape(topRadius: 4, bottomRadius: 6).fill(.black).frame(width: 40, height: 11).offset(x: 6)
                        .overlay(NotchShape(topRadius: 4, bottomRadius: 6).stroke(.white.opacity(0.18)).offset(x: 6))
                    Circle().stroke(Color.accentColor, lineWidth: 1.5).frame(width: 13, height: 13).offset(x: 19, y: 13)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func tile<Icon: View>(_ mode: AppSettings.OpenMode, title: String, detail: String, @ViewBuilder icon: () -> Icon) -> some View {
        let on = selection == mode
        return Button { withAnimation(.snappy) { selection = mode } } label: {
            VStack(alignment: .leading, spacing: 6) {
                icon().frame(width: 56, height: 30, alignment: .topLeading)
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityLabel("\(title): \(detail)")
    }
}
