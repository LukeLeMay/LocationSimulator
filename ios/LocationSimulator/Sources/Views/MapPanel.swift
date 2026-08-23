import MapKit
import SwiftUI

/// The interactive map, with the selected pin.
struct MapPanel: View {
    @Bindable var viewModel: LocationSimulatorViewModel

    var body: some View {
        // MapReader gives the screen-point ↔ coordinate conversion that dropping and dragging
        // a pin both need.
        MapReader { proxy in
            Map(position: $viewModel.cameraPosition) {
                if let selection = viewModel.selected {
                    Annotation(selection.displayTitle, coordinate: selection.coordinate) {
                        PinMarker()
                            .gesture(dragGesture(proxy: proxy))
                    }
                }
            }
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                viewModel.mapRegionChanged(context.region)
            }
            // Long press rather than tap: a plain tap on a map is far too easy to trigger while
            // panning, and would move the pin by accident.
            .gesture(longPressGesture(proxy: proxy))
            .overlay(alignment: .center) { crosshair }
            .overlay(alignment: .bottomTrailing) { centerButton }
        }
        .frame(height: 340)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Gestures

    /// Long-press-then-lift drops a pin where the finger was.
    ///
    /// `LongPressGesture` alone reports no location, so it is sequenced with a zero-distance
    /// drag purely to learn where the press happened.
    private func longPressGesture(proxy: MapProxy) -> some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onEnded { value in
                guard case .second(true, let drag?) = value,
                      let coordinate = proxy.convert(drag.location, from: .local)
                else { return }
                viewModel.dropPin(at: coordinate)
            }
    }

    /// Lets the pin itself be dragged to fine-tune a position.
    private func dragGesture(proxy: MapProxy) -> some Gesture {
        DragGesture(coordinateSpace: .named(MapPanel.mapSpace))
            .onEnded { value in
                guard let coordinate = proxy.convert(value.location, from: .named(MapPanel.mapSpace))
                else { return }
                viewModel.dropPin(at: coordinate)
            }
    }

    private static let mapSpace = "locsim.map"

    // MARK: - Overlays

    /// A faint crosshair, so "Use Center" has something to point at.
    private var crosshair: some View {
        Image(systemName: "plus")
            .font(.system(size: 18, weight: .light))
            .foregroundStyle(.secondary.opacity(0.55))
            .allowsHitTesting(false)
    }

    private var centerButton: some View {
        Button {
            viewModel.useMapCenter()
        } label: {
            Label("Use Center", systemImage: "scope")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
        }
        .padding(12)
    }
}

private struct PinMarker: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(.orange)
                .frame(width: 22, height: 22)
            Circle()
                .strokeBorder(.white, lineWidth: 3)
                .frame(width: 22, height: 22)
        }
        .shadow(radius: 3, y: 1)
        // Enlarges the touch target well beyond the 22pt dot, which is otherwise fiddly to drag.
        .contentShape(Circle().inset(by: -14))
    }
}
