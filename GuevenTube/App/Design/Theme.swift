import SwiftUI
import UIKit

/// Farben und Maße der Android-App (`mobile/MobileTheme.kt`), als hell/dunkel umschaltende iOS-Farben.
/// Alle Bildschirme beziehen ihre Farben von hier, damit die App überall gleich aussieht.
enum GT {
    static let accent = Color(light: 0xCC0029, dark: 0xFF0033)
    /// Fläche hinter weißem Text: in beiden Darstellungen dunkel genug (Kontrast über 4,5:1).
    static let accentFill = Color(light: 0xCC0029, dark: 0xCC0029)
    static let background = Color(light: 0xFFFFFF, dark: 0x0F0F0F)
    /// Chips, Karten, Platzhalter (surfaceContainerHigh der Android-App).
    static let surface = Color(light: 0xF2F2F2, dark: 0x272727)
    static let surfaceHigh = Color(light: 0xE5E5E5, dark: 0x303030)
    static let secondaryText = Color(light: 0x606060, dark: 0xAAAAAA)
    static let live = Color(light: 0xCC0000, dark: 0xCC0000)
    static let success = Color(light: 0x34C759, dark: 0x34C759)

    enum Metric {
        /// Mindestgröße tippbarer Elemente (Apple Human Interface Guidelines).
        static let touch: CGFloat = 44
        static let cornerCard: CGFloat = 20
        static let cornerThumb: CGFloat = 16
        static let page: CGFloat = 16
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light) })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Liquid Glass (iOS 26+) mit Rückfall auf Material. Nur mit Swift 6.2 (Xcode 26) übersetzt; der Rückfall gilt auch für tvOS und ältere iOS-Versionen.
enum GTGlass {
    static var isAvailable: Bool {
        #if os(iOS) && compiler(>=6.2)
        if #available(iOS 26, *) { return true }
        #endif
        return false
    }
}

extension View {
    /// Schwebende Fläche: Glas auf iOS 26+, sonst Material in derselben Form.
    @ViewBuilder func glassSurface<S: Shape>(_ shape: S) -> some View {
        #if os(iOS) && compiler(>=6.2)
        if #available(iOS 26, *) { glassEffect(.regular, in: shape) } else { background(.regularMaterial, in: shape) }
        #else
        background(.regularMaterial, in: shape)
        #endif
    }

    /// Sheets blenden ineinander über statt zu schieben (iOS 27+, nur mit Xcode 27 / Swift 6.4 übersetzt).
    @ViewBuilder func sheetCrossFade() -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27, *) { navigationTransition(.crossFade) } else { self }
        #else
        self
        #endif
    }

    /// Eingabefeld mit runder Kontur: ab iOS 27 `.bordered` + `textInputBorderShape`, davor `.roundedBorder`.
    @ViewBuilder func roundedInputField() -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27, *) { textFieldStyle(.bordered).textInputBorderShape(.roundedRectangle) } else { textFieldStyle(.roundedBorder) }
        #elseif os(iOS)
        textFieldStyle(.roundedBorder)
        #else
        self
        #endif
    }

    /// Reiterleiste fährt beim Scrollen nach unten zu einer kleinen Glaskapsel zusammen (iOS 26+).
    @ViewBuilder func tabBarMinimizesOnScroll() -> some View {
        #if os(iOS) && compiler(>=6.2)
        if #available(iOS 26, *) { tabBarMinimizeBehavior(.onScrollDown) } else { self }
        #else
        self
        #endif
    }
}
