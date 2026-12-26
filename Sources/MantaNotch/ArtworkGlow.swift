import SwiftUI

/// Il colore della copertina diffuso dietro foto, titolo e artista: la foto stessa, molto sfocata.
struct ArtworkGlow: View {
    let image: NSImage?
    let isPlaying: Bool
    var center = UnitPoint.center
    /// Raggio dell'alone, come frazione dello spazio.
    var reach: CGFloat = 0.55

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .saturation(1.5)
                        // Scurita, così il testo bianco si legge anche con copertine chiare.
                        .colorMultiply(Color(white: 0.6))
                        .blur(radius: 36)
                        .id(ObjectIdentifier(image))
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.easeInOut(duration: 0.8), value: image.map { ObjectIdentifier($0) })
        }
        .opacity(isPlaying ? 0.7 : 0.35)
        .animation(.easeInOut(duration: 0.4), value: isPlaying)
        // Un alone attorno a foto e titolo, che svanisce prima dei comandi.
        .mask(EllipticalGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.35),
                                         .init(color: .clear, location: 1)],
                                 center: center, startRadiusFraction: 0, endRadiusFraction: reach))
        // Nessun taglio netto se l'alone arriva al bordo.
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                                     .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2)],
                             startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
