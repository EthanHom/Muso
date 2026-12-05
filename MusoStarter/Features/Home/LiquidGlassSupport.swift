import Foundation
import SwiftUI
import UIKit
import CoreGraphics

/// Groups sibling Liquid Glass controls into a shared iOS 26 GlassEffectContainer when enabled.
struct MusoGlassGroup<Content: View>: View {
    let enabled: Bool
    let spacing: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder let content: () -> Content

    init(enabled: Bool, spacing: CGFloat = 14, @ViewBuilder content: @escaping () -> Content) {
        self.enabled = enabled
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if enabled && !reduceTransparency {
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: spacing) {
                    content()
                }
            } else {
                content()
            }
        } else {
            content()
        }
    }
}

private struct MusoGlassShapeModifier<S: Shape>: ViewModifier {
    let enabled: Bool
    let shape: S
    let tint: Color?
    let interactive: Bool
    let clearStyle: Bool
    let fallbackFill: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if enabled && !reduceTransparency {
            if #available(iOS 26.0, *) {
                content
                    .glassEffect(resolvedGlass, in: shape)
            } else {
                content
                    .background(fallbackFill, in: shape)
            }
        } else {
            content
                .background(fallbackFill, in: shape)
        }
    }

    @available(iOS 26.0, *)
    private var resolvedGlass: Glass {
        var glass: Glass = clearStyle ? .clear : .regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

extension View {
    func musoGlass<S: Shape>(
        enabled: Bool,
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = true,
        clear: Bool = false,
        fallback: Color = Color(.secondarySystemBackground)
    ) -> some View {
        modifier(
            MusoGlassShapeModifier(
                enabled: enabled,
                shape: shape,
                tint: tint,
                interactive: interactive,
                clearStyle: clear,
                fallbackFill: fallback
            )
        )
    }
}

/// Extracts dominant artwork colors on a background task to tint the Now Playing sheet.
struct DynamicArtworkBackground: View {
    let url: URL?
    let localURL: URL?
    let pureBlack: Bool
    let enabled: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var primaryTint: Color = HomePalette.coral
    @State private var secondaryTint: Color = HomePalette.mustard

    private var requestKey: String {
        "\(enabled)-\(localURL?.path ?? "")-\(url?.absoluteString ?? "")"
    }

    var body: some View {
        ZStack {
            HomePalette.playerBackground(pureBlack: pureBlack)
            if enabled {
                LinearGradient(
                    colors: [
                        primaryTint.opacity(colorScheme == .dark ? (pureBlack ? 0.26 : 0.36) : 0.22),
                        secondaryTint.opacity(colorScheme == .dark ? (pureBlack ? 0.10 : 0.18) : 0.10),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .animation(.easeInOut(duration: 0.65), value: primaryTint)
                .animation(.easeInOut(duration: 0.65), value: secondaryTint)
            }
        }
        .ignoresSafeArea()
        .task(id: requestKey) {
            guard enabled else { return }
            let extracted = await ArtworkColorExtractor.extractColors(localURL: localURL, remoteURL: url)
            guard !Task.isCancelled else { return }
            if let extracted {
                primaryTint = extracted.primary
                secondaryTint = extracted.secondary
            } else {
                primaryTint = HomePalette.coral
                secondaryTint = HomePalette.mustard
            }
        }
    }
}

@MainActor
private enum ArtworkColorExtractor {
    private struct RGB: Sendable {
        let r: Double
        let g: Double
        let b: Double
    }

    static func extractColors(localURL: URL?, remoteURL: URL?) async -> (primary: Color, secondary: Color)? {
        let imageData: Data?
        if let localURL, let localData = try? Data(contentsOf: localURL) {
            imageData = localData
        } else if let remoteURL, DownloadPathSanitizer.validateHTTPS(remoteURL) {
            var request = URLRequest(url: remoteURL)
            request.timeoutInterval = 10
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               data.count <= 5_000_000 {
                imageData = data
            } else {
                imageData = nil
            }
        } else {
            imageData = nil
        }

        guard let imageData else { return nil }
        let sampled = await Task.detached(priority: .utility) {
            Self.samplePalette(from: imageData)
        }.value
        guard let sampled else { return nil }
        return (
            Color(red: sampled.0.r, green: sampled.0.g, blue: sampled.0.b),
            Color(red: sampled.1.r, green: sampled.1.g, blue: sampled.1.b)
        )
    }

    nonisolated private static func samplePalette(from data: Data) -> (RGB, RGB)? {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else { return nil }
        let size = 8
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var topSamples: [(rgb: RGB, saturation: Double)] = []
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            let lum = 0.299 * r + 0.587 * g + 0.114 * b
            guard lum > 0.12 && lum < 0.92 else { continue }
            topSamples.append((RGB(r: r, g: g, b: b), sat))
        }
        guard !topSamples.isEmpty else { return nil }
        let sorted = topSamples.sorted { $0.saturation > $1.saturation }
        let primary = sorted[0].rgb
        let secondary = sorted[min(sorted.count - 1, max(1, sorted.count / 3))].rgb
        return (primary, secondary)
    }
}
