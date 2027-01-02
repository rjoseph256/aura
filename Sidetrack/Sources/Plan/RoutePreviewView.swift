import SwiftUI
import MapboxMaps
import Turf
import SidetrackCore
import SidetrackKit

// MARK: - SaveMoment

/// Transient state shown under the route-preview header after the save star
/// is tapped: the "Saved" + Set-as-Home offer, then its confirmation.
enum SaveMoment: Equatable {
    case saved(SavedPlace)          // "Saved" + Set as Home offer
    case homeSet(demoted: Bool)     // confirmation after taking the offer
}

// MARK: - RoutePreviewView

struct RoutePreviewView: View {
    let destination: Place

    @Environment(AppRouter.self) private var router
    @Environment(SettingsStore.self) private var settings
    @Environment(LocationService.self) private var location
    @Environment(SavedPlacesStore.self) private var savedPlaces
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let provider: any SidetrackCore.RoutingProvider = MapboxRoutingProvider()

    // MARK: State

    private enum Phase { case loading, loaded, empty, failed }

    @State private var routes: [Route] = []
    @State private var selected: Route?
    @State private var phase: Phase = .loading
    @State private var viewport: Viewport = .styleDefault
    /// Live camera for the +/- zoom pill (ROH-57). Written every frame by `.onCameraChanged`,
    /// read only at tap time, so it never re-renders this view.
    @State private var cameraBox = MapZoomCameraBox()
    @State private var saveMoment: SaveMoment?
    @State private var saveMomentDismiss: Task<Void, Never>?
    @State private var showFullAlert = false

    // MARK: Body

    var body: some View {
        ZStack(alignment: .bottom) {
            SidetrackTheme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Top ~55 %: map pane
                mapPane
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: .infinity, alignment: .top)

                // Bottom ~45 %: route options panel
                bottomPanel
                    .frame(maxWidth: .infinity)
            }
        }
        // The map ignores the safe area on its own (see mapPane); the VStack respects
        // it, so the back button lands below the status bar without a magic inset.
        .task { await loadRoutes() }
        .onChange(of: selected) { _, newRoute in
            if let route = newRoute {
                fitCamera(to: route, animate: !reduceMotion)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .navigationBarBackButtonHidden(true)
        .swipeBackEnabled(true)
    }

    // MARK: Bottom panel

    private var bottomPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            PreviewHeader(
                destinationName: destination.name,
                isSaved: isSaved,
                saveMoment: saveMoment,
                onToggleSaved: toggleSaved
            ) { saved in
                let demoted = savedPlaces.setHome(id: saved.id)
                setSaveMoment(.homeSet(demoted: demoted))
            }

            // Route options / skeleton / error
            Group {
                switch phase {
                case .loading:
                    skeletonRows
                case .loaded:
                    routeRows
                case .empty:
                    emptyMessage
                case .failed:
                    failedMessage
                }
            }

            Spacer(minLength: 12)

            // CTA
            startButton
                .padding(.horizontal, SidetrackTheme.Spacing.xxl)
                .padding(.bottom, SidetrackTheme.Spacing.xxl)
        }
        .background(SidetrackTheme.background)
        .alert("Saved places is full. Remove one to save another.",
               isPresented: $showFullAlert) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: Save star

    private var isSaved: Bool { savedPlaces.isSaved(destination) }

    private func toggleSaved() {
        if savedPlaces.savedPlace(for: destination) != nil {
            savedPlaces.unsave(destination)   // no moment on unsave
            setSaveMoment(nil)
            return
        }
        switch savedPlaces.save(destination, subtitle: destination.subtitle) {
        case .full: showFullAlert = true
        case let .saved(saved): setSaveMoment(.saved(saved))
        }
    }

    /// House convention: animate the moment change unless Reduce Motion is on.
    private func setSaveMoment(_ moment: SaveMoment?) {
        saveMomentDismiss?.cancel()
        withMomentAnimation { saveMoment = moment }
        guard moment != nil else { return }
        saveMomentDismiss = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            withMomentAnimation { saveMoment = nil }
        }
    }

    private func withMomentAnimation(_ change: () -> Void) {
        guard !reduceMotion else { return change() }
        withAnimation(.easeOut(duration: 0.2), change)
    }

    // MARK: Route rows

    /// One vertical scale shared across every option's elevation sparkline, so a flat
    /// route and a hilly one compare honestly at a glance. nil when no option has a profile.
    private var sharedElevationRange: ClosedRange<Double>? {
        let all = routes.flatMap(\.elevationProfile)
        guard let lo = all.min(), let hi = all.max() else { return nil }
        return lo...hi
    }

    private var routeRows: some View {
        VStack(spacing: SidetrackTheme.Spacing.sm) {
            ForEach(routes) { route in
                RouteOptionRow(
                    route: route,
                    units: settings.units,
                    isSelected: selected?.id == route.id,
                    reduceMotion: reduceMotion,
                    elevationRange: sharedElevationRange
                ) {
                    selected = route
                }
            }
        }
        .padding(.horizontal, SidetrackTheme.Spacing.xxl)
    }

    // MARK: Skeleton rows

    private var skeletonRows: some View {
        VStack(spacing: 0) {
            VStack(spacing: SidetrackTheme.Spacing.sm) {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonRow(reduceMotion: reduceMotion)
                }
            }
            .padding(.horizontal, SidetrackTheme.Spacing.xxl)

            // Calm loading label below skeletons
            Text("Finding bike routes…")
                .font(.footnote)
                .foregroundStyle(SidetrackTheme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, SidetrackTheme.Spacing.sm)
                .padding(.horizontal, SidetrackTheme.Spacing.xxl)
        }
    }

    // MARK: Empty / failed states

    private var emptyMessage: some View {
        statusMessage("No bike route found to here — try another destination.")
    }

    private var failedMessage: some View {
        statusMessage("Couldn't fetch routes right now. Check your connection and try again.")
    }

    private func statusMessage(_ text: String) -> some View {
        VStack(spacing: SidetrackTheme.Spacing.lg) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(SidetrackTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, SidetrackTheme.Spacing.xxl)
            backButton
        }
        .frame(maxWidth: .infinity)
    }

    private var backButton: some View {
        Button {
            router.pop()
        } label: {
            Text("Back")
                .font(.headline)
                .foregroundStyle(SidetrackTheme.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(SidetrackTheme.surface, in: Capsule())
                .padding(.horizontal, SidetrackTheme.Spacing.xxl)
        }
        .buttonStyle(.plain)
    }

    // MARK: Start CTA

    private var startButton: some View {
        VStack(spacing: SidetrackTheme.Spacing.sm) {
            Button("Start RIDE") {
                if let selected {
                    router.push(.navigate(route: selected, destination: destination))
                }
            }
            .buttonStyle(.ctaPrimary)
            .disabled(selected == nil)
            .accessibilityIdentifier(RideTestID.previewStart)

            Button("Ride together") {
                if let selected {
                    // The destination travels with the route: the lobby names it (D5.4), and this
                    // was the one entry in the app that dropped it. `.navigate` at :241 has always
                    // carried both.
                    router.startGroupRide(.create(route: selected, place: destination))
                }
            }
            .buttonStyle(.ctaSecondary)
            .disabled(selected == nil)
        }
        .animation(.easeOut(duration: 0.18), value: selected?.id)
    }

    // MARK: Data loading

    private func loadRoutes() async {
        phase = .loading
        #if DEBUG
        // Golden-ride harness (ROH-93): a simulated ride previews the bundled fixture
        // as its one route — no Directions network, no location.current() stall.
        // Setting `selected` drives the production onChange → fitCamera path; the
        // .loading→.loaded machine and auto-select-from-a-real-fetch stay ungated by
        // design (spec §2).
        if SimulatedRideConfig.current != nil {
            do {
                let route = try GoldenRideFixture.route()
                routes = [route]
                selected = route
                phase = .loaded
                return
            } catch {
                // Defensive-only: the fixture is always bundled. Fail loudly in Debug,
                // then fall through to the real fetch rather than wedging the preview.
                assertionFailure("Golden-ride fixture route failed to load: \(error)")
            }
        }
        #endif
        let origin = await location.current()
        let request = RouteRequest(origin: origin, destination: destination.coordinate)
        do {
            let fetched = try await provider.routes(for: request)
            routes = fetched
            phase = fetched.isEmpty ? .empty : .loaded
            selected = fetched.first
            if let first = fetched.first {
                fitCamera(to: first, animate: false)
            }
        } catch {
            phase = .failed
        }
    }

    // MARK: Camera helpers

    private func fitCamera(to route: Route, animate: Bool) {
        guard route.geometry.count > 1 else { return }
        let coords = route.geometry.map {
            LocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        }
        let lineString = LineString(coords)
        let targetViewport = Viewport.overview(
            geometry: lineString,
            geometryPadding: .init(top: 48, leading: 24, bottom: 48, trailing: 24),
            maxZoom: 16
        )
        if animate {
            withViewportAnimation(.easeOut(duration: 0.45)) {
                viewport = targetViewport
            }
        } else {
            viewport = targetViewport
        }
    }
}

// MARK: - Map pane (extension keeps the main type body under the length limit)

private extension RoutePreviewView {
    /// Scale bar below the floating back control. Margins are safe-area-relative (SDK
    /// contract), so no GeometryReader and no device-dependent term.
    var previewOrnaments: OrnamentOptions {
        var options = OrnamentOptions()
        options.scaleBar.margins = CGPoint(x: 8, y: MapOrnamentMetrics.belowTopControlMargin)
        return options
    }

    var mapPane: some View {
        ZStack(alignment: .topLeading) {
            Map(viewport: $viewport) {
                if let route = selected, route.geometry.count > 1 {
                    // Casing is the annotation's own `lineBorder*` (one layer, z-correct by
                    // construction) — NOT a second polyline underneath, which Mapbox is free
                    // to order either way within one annotation manager.
                    //
                    // READ BEFORE CHANGING THESE TWO NUMBERS. Mapbox's line border is drawn
                    // *inset*: it eats into `lineWidth` rather than adding to it, so the
                    // visible mint core is `lineWidth - 2 * lineBorderWidth`. This is not in
                    // Mapbox's documentation and cannot be read out of the SDK source (the
                    // rendering is in the compiled MapboxCoreMaps.xcframework) — it was
                    // measured off rendered frames: 5/2 collapsed the mint run to a fifth of
                    // its former width, matching the inset prediction exactly.
                    //
                    // So the width carries twice the border on top of the core we want.
                    // 8 − 2×1.5 = 5pt of mint, which is both the pre-casing width here and
                    // share-card parity (`ShareCardLayout` strokes mint 5 under casing 8).
                    PolylineAnnotationGroup {
                        PolylineAnnotation(
                            lineCoordinates: route.geometry.map {
                                CLLocationCoordinate2D(latitude: $0.latitude,
                                                       longitude: $0.longitude)
                            }
                        )
                        .lineColor(StyleColor(SidetrackTheme.routeUIColor))
                        .lineWidth(SidetrackTheme.RouteStroke.width)
                        .lineBorderColor(StyleColor(SidetrackTheme.routeCasingUIColor))
                        .lineBorderWidth(SidetrackTheme.RouteStroke.casingWidth)
                    }
                    // Caps/joins are layer-level in MapboxMaps 11, so they live on the group.
                    .lineCap(.round)
                    .lineJoin(.round)

                    // Endpoint markers. The origin gets a *ring*, not a puck-alike: on a
                    // denied-permission preview `geometry.first` is the fallback coordinate,
                    // and a dot there would falsely assert "you are here" (spec §4).
                    if let origin = route.geometry.first {
                        MapViewAnnotation(
                            coordinate: CLLocationCoordinate2D(latitude: origin.latitude,
                                                               longitude: origin.longitude)
                        ) {
                            OriginRingView()
                        }
                        .allowOverlapWithPuck(true)
                    }
                    if let destination = route.geometry.last {
                        MapViewAnnotation(
                            coordinate: CLLocationCoordinate2D(latitude: destination.latitude,
                                                               longitude: destination.longitude)
                        ) {
                            DestinationMarkerView()
                        }
                        .allowOverlapWithPuck(true)
                    }
                }
            }
            .mapStyle(settings.displayedMapStyle(showing: selected?.geometry ?? [destination.coordinate]).mapboxStyle)
            // Mirror the live camera into the zoom box. Must precede `.ignoresSafeArea()`
            // (a type-erasing View modifier) to stay in the Map-only modifier chain.
            .onCameraChanged { ctx in
                cameraBox.zoom = ctx.cameraState.zoom
                cameraBox.center = ctx.cameraState.center
                cameraBox.bearing = ctx.cameraState.bearing
                cameraBox.pitch = ctx.cameraState.pitch
            }
            // `.ornamentOptions(_:)` also returns `Map`, so it must precede `.ignoresSafeArea()`
            // too — same reasoning as `.onCameraChanged` above.
            .ornamentOptions(previewOrnaments)
            .ignoresSafeArea()

            // Back chevron — HUDControlButton carries the 44pt hit area and the
            // Reduce Transparency fallback.
            Button {
                router.pop()
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(HUDControlButton())
            .accessibilityLabel("Back")
            .padding(.top, SidetrackTheme.Spacing.sm)   // sits in the safe area
            .padding(.leading, SidetrackTheme.Spacing.lg)
        }
        // +/- zoom pill (ROH-57), top-trailing so it mirrors the back chevron and clears the
        // route-options panel seam below. `.standard` sizing — the rider is stationary here.
        .overlay(alignment: .topTrailing) {
            MapZoomControl(metrics: .standard,
                           onZoomIn: { zoomStep(.zoomIn) },
                           onZoomOut: { zoomStep(.zoomOut) })
                .padding(.top, SidetrackTheme.Spacing.sm)
                .padding(.trailing, SidetrackTheme.Spacing.lg)
        }
    }

    /// Steps the preview map zoom for a +/- tap (ROH-57). The preview never follows a puck, so
    /// this always zooms around the current center. Snaps under Reduce Motion, otherwise a quick
    /// 0.3s flick. No-op until the first camera frame gives us a finite center + zoom.
    func zoomStep(_ direction: MapZoomStep.Direction) {
        guard let center = cameraBox.center, cameraBox.zoom.isFinite else { return }
        let target = MapZoomStep.stepped(from: cameraBox.zoom, direction)
        let next = Viewport.camera(center: center, zoom: target,
                                   bearing: cameraBox.bearing, pitch: cameraBox.pitch)
        if reduceMotion {
            viewport = next
        } else {
            withViewportAnimation(.easeOut(duration: 0.3)) { viewport = next }
        }
    }
}
