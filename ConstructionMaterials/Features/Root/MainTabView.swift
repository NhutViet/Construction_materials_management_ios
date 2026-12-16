import SwiftUI

struct MainTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var reminderRouter: DeliveryReminderRouter

    @State private var selectedTab: String = {
        let tab = ProcessInfo.processInfo.environment["IOS_TEST_TAB"] ?? "dashboard"
        let validTabs = ["dashboard", "orders", "stockIn", "deliveryHistory", "inventory"]
        return validTabs.contains(tab) ? tab : "dashboard"
    }()
    @State private var showSideMenu = false
    @State private var activeMenuPage: SideMenuPage?

    private let mainTabs = ["dashboard", "orders", "stockIn", "deliveryHistory", "inventory"]

    var body: some View {
        ZStack(alignment: .leading) {
            TabView(selection: $selectedTab) {
                NavigationStack {
                    DashboardView()
                        .sideMenuToolbar()
                        .mainTabSwipe(selectedTab: $selectedTab, tabs: mainTabs, isEnabled: !showSideMenu)
                }
                .tabItem { Label("Tổng quan", systemImage: "chart.bar.fill") }
                .tag("dashboard")

                NavigationStack {
                    OrdersView()
                        .sideMenuToolbar()
                        .mainTabSwipe(selectedTab: $selectedTab, tabs: mainTabs, isEnabled: !showSideMenu)
                }
                .tabItem { Label("Đơn hàng", systemImage: "doc.text.fill") }
                .tag("orders")

                NavigationStack {
                    StockInListView()
                        .sideMenuToolbar()
                        .mainTabSwipe(selectedTab: $selectedTab, tabs: mainTabs, isEnabled: !showSideMenu)
                }
                .tabItem { Label("Nhập hàng", systemImage: "tray.and.arrow.down.fill") }
                .tag("stockIn")

                NavigationStack {
                    DeliveryHistoryView()
                        .sideMenuToolbar()
                        .mainTabSwipe(selectedTab: $selectedTab, tabs: mainTabs, isEnabled: !showSideMenu)
                }
                .tabItem { Label("Lịch sử", systemImage: "clock.arrow.circlepath") }
                .tag("deliveryHistory")

                NavigationStack {
                    InventoryView()
                        .sideMenuToolbar()
                        .mainTabSwipe(selectedTab: $selectedTab, tabs: mainTabs, isEnabled: !showSideMenu)
                }
                .tabItem { Label("Hàng hoá", systemImage: "shippingbox.fill") }
                .tag("inventory")
            }
            .tint(AppTheme.primary)

            if showSideMenu {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { closeSideMenu() }
                    .transition(.opacity)

                SideMenuView(
                    onSelect: { page in
                        closeSideMenu()
                        activeMenuPage = page
                    },
                    onOpenProfile: {
                        closeSideMenu()
                        activeMenuPage = .profile
                    },
                    onClose: closeSideMenu
                )
                .transition(.move(edge: .leading))
                .zIndex(1)
            }
        }
        .animation(.easeOut(duration: 0.2), value: showSideMenu)
        .environment(\.openSideMenu) {
            withAnimation(.easeOut(duration: 0.2)) {
                showSideMenu = true
            }
        }
        .fullScreenCover(item: $activeMenuPage) { page in
            NavigationStack {
                page.destination
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button {
                                activeMenuPage = nil
                            } label: {
                                Label("Đóng", systemImage: "xmark")
                            }
                        }
                    }
            }
        }
        .task {
            let granted = await DeliveryReminderService.shared.requestAuthorization()
            if granted {
                await DeliveryReminderService.shared.syncReminders()
            }
            #if DEBUG
            if let screen = ProcessInfo.processInfo.environment["IOS_TEST_SCREEN"] {
                switch screen {
                case "profile": activeMenuPage = .profile
                case "profileEdit": activeMenuPage = .profile
                case "today": activeMenuPage = .today
                case "customers": activeMenuPage = .customers
                case "payments": activeMenuPage = .payments
                case "revenue": activeMenuPage = .revenue
                case "sideMenu": showSideMenu = true
                default: break
                }
            }
            #endif
        }
        .onReceive(reminderRouter.$openCounter) { _ in
            guard reminderRouter.pendingInvoiceId != nil else { return }
            activeMenuPage = nil
            showSideMenu = false
            selectedTab = "orders"
        }
        .onReceive(NotificationCenter.default.publisher(for: .invoicesDidChange)) { _ in
            Task { await DeliveryReminderService.shared.syncReminders() }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task { await DeliveryReminderService.shared.syncReminders() }
        }
    }

    private func closeSideMenu() {
        withAnimation(.easeOut(duration: 0.2)) {
            showSideMenu = false
        }
    }
}

private extension View {
    /// Vuốt ngang trên trang chính để chuyển tab. Bỏ qua vuốt từ mép trái
    /// để không giành cử chỉ vuốt quay lại của NavigationStack.
    func mainTabSwipe(selectedTab: Binding<String>, tabs: [String], isEnabled: Bool) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: 40)
                .onEnded { value in
                    guard isEnabled else { return }
                    let horizontal = value.translation.width
                    let vertical = value.translation.height
                    guard abs(horizontal) > 60, abs(horizontal) > abs(vertical) * 1.4 else { return }
                    guard value.startLocation.x > 24 else { return }
                    guard let index = tabs.firstIndex(of: selectedTab.wrappedValue) else { return }

                    if horizontal < 0, index < tabs.count - 1 {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            selectedTab.wrappedValue = tabs[index + 1]
                        }
                    } else if horizontal > 0, index > 0 {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            selectedTab.wrappedValue = tabs[index - 1]
                        }
                    }
                }
        )
    }
}
