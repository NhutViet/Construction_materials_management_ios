import SwiftUI

struct MainTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var reminderRouter: DeliveryReminderRouter

    @State private var selectedTab: String = {
        let tab = ProcessInfo.processInfo.environment["IOS_TEST_TAB"] ?? "dashboard"
        let validTabs = ["dashboard", "stockIn", "orders", "today", "inventory"]
        return validTabs.contains(tab) ? tab : "dashboard"
    }()
    @State private var showSideMenu = false
    @State private var activeMenuPage: SideMenuPage?

    var body: some View {
        ZStack(alignment: .leading) {
            TabView(selection: $selectedTab) {
                NavigationStack {
                    DashboardView()
                        .sideMenuToolbar()
                }
                .tabItem { Label("Tổng quan", systemImage: "chart.bar.fill") }
                .tag("dashboard")

                NavigationStack {
                    StockInListView()
                        .sideMenuToolbar()
                }
                .tabItem { Label("Nhập hàng", systemImage: "tray.and.arrow.down.fill") }
                .tag("stockIn")

                NavigationStack {
                    OrdersView()
                        .sideMenuToolbar()
                }
                .tabItem { Label("Đơn hàng", systemImage: "doc.text.fill") }
                .tag("orders")

                NavigationStack {
                    TodayView()
                        .sideMenuToolbar()
                }
                .tabItem { Label("Hôm nay", systemImage: "sun.max.fill") }
                .tag("today")

                NavigationStack {
                    InventoryView()
                        .sideMenuToolbar()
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
            let skipNotifications = ProcessInfo.processInfo.environment["IOS_TEST_SKIP_NOTIFICATIONS"] == "1"
            if !skipNotifications {
                let granted = await DeliveryReminderService.shared.requestAuthorization()
                if granted {
                    await DeliveryReminderService.shared.syncReminders()
                }
            }
            #if DEBUG
            if let screen = ProcessInfo.processInfo.environment["IOS_TEST_SCREEN"] {
                switch screen {
                case "profile": activeMenuPage = .profile
                case "profileEdit": activeMenuPage = .profile
                case "today": selectedTab = "today"
                case "deliveryHistory": activeMenuPage = .deliveryHistory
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
