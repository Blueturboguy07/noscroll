import SwiftUI
import UIKit

/// The home screen: one service at a time in a horizontal carousel, with the
/// number of its blocks that are on above it and that service's settings below.
///
/// One service per page rather than a grid, because the grid invites browsing —
/// and an app about not browsing should open onto a decision, not a menu.
struct HomeView: View {
    @EnvironmentObject private var state: AppState

    @State private var selection: String = AppState.services[0].id
    @State private var openService: AppState.Service?
    @State private var showSettingsFor: AppState.Service?
    @State private var showWidgetBanner = AppState.hasWidget
    /// The sentence under the count was tapped: how to stop the service's own app too.
    @State private var showOwnAppSteps: AppState.Service?
    /// The banner was tapped: the widget steps are on screen.
    @State private var showWidgetSteps = false

    init() {
        // The page dots under the carousel: ink on paper, so they can be seen (the default dots are
        // white on a light background).
        UIPageControl.appearance().currentPageIndicatorTintColor = UIColor(Theme.ink)
        UIPageControl.appearance().pageIndicatorTintColor = UIColor(Theme.inkSoft).withAlphaComponent(0.7)
    }

    var body: some View {
        // A page that is higher than the screen (a small iPhone, landscape) scrolls. Without that, the title bar
        // with its buttons is above the top of the screen.
        ViewThatFits(in: .vertical) {
            page
            ScrollView { page }
        }
        .readableWidth()
        .background(Theme.paper.ignoresSafeArea())
        .fullScreenCover(item: $openService) { WebScreen(service: $0) }
        .sheet(item: $showSettingsFor) { ServiceSettingsView(service: $0) }
        .sheet(item: $showOwnAppSteps) { OwnAppView(service: $0) }
        // The banner: the three steps to add a widget.
        .sheet(isPresented: $showWidgetSteps) {
            WidgetsScreen(onSetUp: { showWidgetSteps = false }, onLater: { showWidgetSteps = false },
                          stepsFirst: true, laterTitle: "Close")
        }
        // A widget tap lands here: select that service and open it straight
        // away, so the shortcut is one tap rather than two.
        // The step "Found a bug? Have an idea?" can lie over Home: nothing opens under it.
        .onChange(of: state.pendingService) { _, id in if id != nil { PublikReport.stepAside { openPending(id) } } }
        // A tap that came while Sign in with publik was on screen is already set.
        .onAppear { openPending(state.pendingService); PublikReport.page("Home") }
    }

    private var page: some View {
        VStack(spacing: 0) {
            titleBar

            if showWidgetBanner {
                widgetBanner.padding(.horizontal, 18).padding(.top, 4)
            }

            Spacer(minLength: 0)

            blocks
            carousel

            Spacer(minLength: 0)

            if let service = AppState.service(selection) {
                settingsCard(service)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 10)
            }
        }
    }

    private func openPending(_ id: String?) {
        guard let id, let service = AppState.service(id) else { return }
        selection = id
        openService = service
        state.pendingService = nil
    }

    // MARK: - Pieces

    private var titleBar: some View {
        // "Open Instagram": the button opens the service the carousel shows.
        let name = AppState.service(selection)?.name ?? ""
        return HStack {
            // On one line where there is room (iPad, landscape); on two lines on an upright iPhone.
            ViewThatFits(in: .horizontal) {
                Text(AppState.appName)
                    .font(Theme.display(31))
                    .lineLimit(1)
                Text(AppState.appName)
                    .font(Theme.display(21))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
            BugButton()
            Button {
                if let s = AppState.service(selection) { openService = s }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 14, weight: .bold))
                    Text("Open \(name)")
                        .font(Theme.display(15, .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(Color(hex: 0x725A20)) // 5.2:1 on the capsule
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Color(hex: 0xF0E4C8), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(hex: 0xD9C79C), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(name)")
            .layoutPriority(1) // the title makes room, not this button
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
    }

    private var widgetBanner: some View {
        HStack(spacing: 12) {
            // A tap on the banner opens the steps to add a widget.
            Button { showWidgetSteps = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(
                            LinearGradient(colors: [Color(hex: 0xE1306C), Color(hex: 0xF77737)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    Text("Add apps to your home screen")
                        .font(Theme.display(16, .bold))
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the steps to add a widget")
            Button {
                withAnimation(.snappy) { showWidgetBanner = false }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.inkSoft)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        // The 44 pt close button keeps the banner at its old height (58 pt).
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 7)
        .background(Theme.paperRaised.opacity(0.75), in: Capsule())
    }

    /// How many of this service's blocks are on. A real number from the
    /// switches; this build has no Screen Time, so it shows no time figure.
    private var blocks: some View {
        let count = state.blockCount(for: selection)
        return VStack(spacing: 2) {
            Text("\(AppState.service(selection)?.name.uppercased() ?? "") BLOCKS ON")
                .font(Theme.eyebrow(13))
                .tracking(2.2)
                .foregroundStyle(Theme.inkSoft)
            Text("\(count.on) of \(count.total)")
                .font(Theme.display(52))
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
            Button {
                if let s = AppState.service(selection) { showSettingsFor = s }
            } label: {
                HStack(spacing: 3) {
                    Text("see details").font(Theme.body(15, .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(Theme.inkSoft)
                .padding(.horizontal, 8)
                .tapTarget()
            }
            .buttonStyle(.plain)
            if let service = AppState.service(selection) {
                Button { showOwnAppSteps = service } label: {
                    HStack(spacing: 5) {
                        Text("Works here, not in the \(service.name) app")
                            .font(Theme.body(14))
                        Image(systemName: "info.circle").font(.system(size: 13))
                    }
                    .foregroundStyle(Theme.inkSoft)
                    .padding(.horizontal, 8)
                    .tapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows how to stop the \(service.name) app too")
            }
        }
        .padding(.bottom, 6)
    }

    private var carousel: some View {
        TabView(selection: $selection) {
            ForEach(AppState.services) { service in
                ServiceTile(service: service) { openService = service }
                    .tag(service.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .never))
        .frame(height: 250)
        .animation(.snappy, value: selection)
    }

    private func settingsCard(_ service: AppState.Service) -> some View {
        Button { showSettingsFor = service } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(service.name) Settings")
                        .font(Theme.display(21, .bold))
                        .foregroundStyle(Theme.ink)
                    Text("Customize what's blocked")
                        .font(Theme.body(15))
                        .foregroundStyle(Theme.ink.opacity(0.8))
                }
                Spacer()
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(18)
            .background(service.gradient.opacity(0.9),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

}

/// What this app can and cannot do about the service's own app, in two choices.
struct OwnAppView: View {
    let service: AppState.Service
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("The \(service.name) app is not blocked")
                .font(Theme.display(27))
                .foregroundStyle(Theme.ink)
            Text("\(AppState.homeScreenName) blocks inside itself only. To stop the other way in, choose one:")
                .font(Theme.body(17))
                .foregroundStyle(Theme.ink)
            choice("trash", "Delete the \(service.name) app", "Your account stays. Use it here.")
            choice("hourglass", "Or limit it", "In Settings, open Screen Time and set a time limit for it.")
            Spacer(minLength: 0)
            PrimaryButton(title: "Done") { dismiss() }
        }
        .padding(22)
        .background(Theme.paper.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }

    private func choice(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.body(17, .semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(Theme.body(15)).foregroundStyle(Theme.inkSoft)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One service in the carousel.
struct ServiceTile: View {
    let service: AppState.Service
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Button(action: onOpen) {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(service.gradient)
                    .frame(width: 152, height: 152)
                    .overlay {
                        // An SF Symbol, not the service's logo: the logos are not ours to copy.
                        Image(systemName: service.symbol)
                            .font(.system(size: 58, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Open \(service.name)")
                    .overlay(alignment: .bottom) {
                        if service.beta {
                            Text("BETA")
                                .font(Theme.display(11, .heavy))
                                .tracking(1)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.75), in: Capsule())
                                .offset(y: 10)
                        }
                    }
                    .shadow(color: service.tintDark.opacity(0.35), radius: 22, y: 12)
            }
            .buttonStyle(.plain)

            Text(service.name)
                .font(Theme.body(15, .semibold))
                .foregroundStyle(Theme.inkSoft)
                .padding(.top, 14)
        }
    }
}
