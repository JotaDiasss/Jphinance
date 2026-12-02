import SwiftUI
import AppKit

@main @MainActor struct JphinanceApp: App {
    @StateObject private var store = Store()
    @AppStorage("jphinance.theme") private var theme = "light"
    var body: some Scene {
        WindowGroup("Jphinance") {
            Dashboard().environmentObject(store)
                .environment(\.locale, Locale(identifier: "pt_BR"))
                .preferredColorScheme(AppTheme.isDark(theme) ? .dark : .light)
                .id(theme)
                .tint(.mintLeaf)
                #if os(macOS)
                .frame(minWidth: 550, minHeight: 460)
                #endif
        }
    }
}
enum AppTheme: String, CaseIterable {
    case light, dark, terracottaLight, terracottaDark, amethystLight, amethystDark, sandOlive, coffeeCopper, petroleumIce

    var title: String {
        switch self {
        case .light: "Branco e verde"
        case .dark: "Escuro e verde"
        case .terracottaLight: "Terracota claro"
        case .terracottaDark: "Terracota escuro"
        case .amethystLight: "Ametista claro"
        case .amethystDark: "Ametista escuro"
        case .sandOlive: "Areia e oliva"
        case .coffeeCopper: "Café e cobre"
        case .petroleumIce: "Azul petróleo e gelo"
        }
    }

    var dark: Bool { self == .dark || self == .terracottaDark || self == .amethystDark || self == .coffeeCopper }
    static func isDark(_ value: String) -> Bool { AppTheme(rawValue: value)?.dark ?? false }
    static var current: AppTheme { AppTheme(rawValue: UserDefaults.standard.string(forKey: "jphinance.theme") ?? "light") ?? .light }

    var background: String {
        switch self {
        case .light: "#FFFFFF"; case .dark: "#0A0D0B"
        case .terracottaLight: "#FAF6F0"; case .terracottaDark: "#171412"
        case .amethystLight: "#F8F6FC"; case .amethystDark: "#17131F"
        case .sandOlive: "#F3EFDF"; case .coffeeCopper: "#1E1917"
        case .petroleumIce: "#EEF5F4"
        }
    }
    var panel: String {
        switch self {
        case .light: "#FFFFFF"; case .dark: "#1C1E1D"
        case .terracottaLight: "#FFFCF8"; case .terracottaDark: "#25201D"
        case .amethystLight: "#FFFFFF"; case .amethystDark: "#241D30"
        case .sandOlive: "#FFFCF3"; case .coffeeCopper: "#302723"
        case .petroleumIce: "#FFFFFF"
        }
    }
    var accent: String {
        switch self {
        case .light: "#006B3C"; case .dark: "#A1EFC7"
        case .terracottaLight: "#B85C38"; case .terracottaDark: "#E08A55"
        case .amethystLight: "#6843A6"; case .amethystDark: "#B99AF2"
        case .sandOlive: "#667744"; case .coffeeCopper: "#BC7955"
        case .petroleumIce: "#17646C"
        }
    }
    var hero: String {
        switch self {
        case .light, .dark: "#153425"
        case .terracottaLight, .terracottaDark: "#753D2C"
        case .amethystLight, .amethystDark: "#4F3474"
        case .sandOlive: "#4A5B37"
        case .coffeeCopper: "#68452F"
        case .petroleumIce: "#174E56"
        }
    }
    var border: String {
        switch self {
        case .light: "#DCE8DF"; case .dark: "#353B37"
        case .terracottaLight: "#EADDD3"; case .terracottaDark: "#493A34"
        case .amethystLight: "#E7DFF0"; case .amethystDark: "#4A3D58"
        case .sandOlive: "#DDDCC7"; case .coffeeCopper: "#57453A"
        case .petroleumIce: "#D7E6E6"
        }
    }
}

extension Color {
    private static func palette(_ key: KeyPath<AppTheme, String>) -> Color {
        Color(nsColor: NSColor(name: nil) { _ in
            let hex = AppTheme.current[keyPath: key].dropFirst()
            let number = Int(hex, radix: 16) ?? 0
            return NSColor(red: CGFloat((number >> 16) & 255) / 255,
                           green: CGFloat((number >> 8) & 255) / 255,
                           blue: CGFloat(number & 255) / 255, alpha: 1)
        })
    }
    static let mintLeaf = palette(\.accent)
    static let pine = palette(\.hero)
    static let carbon = palette(\.background)
    static let themePanel = palette(\.panel)
    static let themeBorder = palette(\.border)
}
struct FinanceButtonStyle: ButtonStyle {
    enum Appearance { case standard, primary, navigation }
    let appearance: Appearance
    init(appearance: Appearance = .standard) { self.appearance = appearance }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if appearance == .primary {
            configuration.label
                .font(.system(size: 14, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .foregroundStyle(colorScheme == .dark ? Color.carbon : .white)
                .padding(.horizontal, 16).frame(minHeight: 34)
                .background(hovering && enabled ? Color.mintLeaf.opacity(0.82) : Color.mintLeaf, in: Capsule())
                .contentShape(Capsule())
                .onHover { hovering = $0 }
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .opacity(enabled ? 1 : 0.45)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
        } else {
            let navigation = appearance == .navigation
            let fill: Color = navigation ? .clear : Color.primary.opacity(0.09)
            configuration.label
                .padding(.horizontal, navigation ? 0 : 10)
                .padding(.vertical, navigation ? 0 : 5)
                .foregroundStyle(Color.primary)
                .background(fill, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: navigation ? 14 : 8)
                        .fill(Color.mintLeaf.opacity(hovering && enabled ? 0.11 : 0))
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .offset(y: hovering && enabled && !reduceMotion && !configuration.isPressed ? -1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovering)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
                .opacity(!enabled ? 0.45 : (configuration.isPressed ? 0.78 : 1))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
        }
    }
}
enum Page: String, CaseIterable {
    case home = "Resumo", agenda = "Agenda", monthly = "Gastos fixos", goal = "Meta", savings = "Caixinhas", settings = "Ajustes"
    var icon: String {
        switch self {
        case .home: return "square.grid.2x2"
        case .agenda: return "calendar"
        case .monthly: return "repeat"
        case .goal: return "scope"
        case .savings: return "archivebox"
        case .settings: return "slider.horizontal.3"
        }
    }
}
enum Editor: Identifiable {
    case expense(Expense?), budget, goal
    var id: String {
        switch self { case .expense(let e): return e?.id.uuidString ?? "expense"; case .budget: return "budget"; case .goal: return "goal" }
    }
}
struct FinanceGlass: View {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            shape.fill(Color.themePanel)
            shape.strokeBorder(Color.themeBorder, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.10), radius: 4, x: 0, y: 4)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct Panel<Inner: View>: View {
    let content: Inner
    var fillHeight: Bool
    init(fillHeight: Bool = false, @ViewBuilder content: () -> Inner) {
        self.fillHeight = fillHeight
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) { content }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
            .background(FinanceGlass(radius: 22))
    }
}
struct EqualHeightColumns: Layout {
    var spacing: CGFloat = 18

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width ?? 680
        let columnWidth = max(0, (width - spacing * CGFloat(subviews.count - 1)) / CGFloat(subviews.count))
        let height = subviews.map {
            $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let width = max(0, (bounds.width - spacing * CGFloat(subviews.count - 1)) / CGFloat(subviews.count))
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (width + spacing), y: bounds.minY),
                          anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

struct Dashboard: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("jphinance.theme") private var theme = "light"
    @Environment(\.colorScheme) private var colorScheme
    @State private var forward = true
    @State private var page = Page.home
    @State private var editor: Editor?
    @State private var date = Date()
    @State private var wholeMonth = true
    @State private var removing: Expense?
    @State private var confirmingGoalRemoval = false
    @State private var goalMovement: FundAction?
    @State private var report: ExpenseReport?
    @State private var link = ""
    @State private var pairing = false
    var monthRows: [Expense] { store.entries(in: Date()) }
    var spent: Int { monthRows.reduce(0) { $0 + $1.cents } }
    func select(_ next: Page) {
        guard next != page else { return }
        forward = Page.allCases.firstIndex(of: next)! > Page.allCases.firstIndex(of: page)!
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) { page = next }
    }
    private static let sidebarWidth: CGFloat = 224
    private static let coin = Bundle.main.url(forResource: "JPCoin", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    var wordmark: some View {
        HStack(spacing: 10) {
            if let coin = Self.coin {
                Image(nsImage: coin).resizable().interpolation(.high)
                    .scaledToFit().frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
            }
            Text("Jphinance")
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }.accessibilityElement(children: .combine)
    }
    var body: some View {
        GeometryReader { geo in
            let rail = geo.size.width >= 980
            ZStack {
                Color.carbon.ignoresSafeArea()
                RadialGradient(colors: [Color.mintLeaf.opacity(colorScheme == .light ? 0.045 : 0.075), Color.pine.opacity(colorScheme == .light ? 0.035 : 0.28), .clear], center: .topTrailing, startRadius: 10, endRadius: 610).ignoresSafeArea()
                RadialGradient(colors: [Color.pine.opacity(colorScheme == .light ? 0.025 : 0.36), .clear], center: .bottomLeading, startRadius: 15, endRadius: 460).ignoresSafeArea()
                HStack(alignment: .top, spacing: 0) {
                    if rail {
                        VStack(alignment: .leading, spacing: 24) {
                            wordmark
                            ForEach(Page.allCases, id: \.self) { item in nav(item, tall: false) }
                            Spacer()
                        }.padding(22).frame(width: Self.sidebarWidth).background(.ultraThinMaterial)
                    }
                    ZStack(alignment: .top) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 23) {
                                if !rail { wordmark }
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if page == .home { Text(Date(), format: .dateTime.month(.wide).year()).textCase(.uppercase).tracking(1.4).font(.caption.weight(.semibold)).foregroundStyle(Color.mintLeaf) }
                                        Text(page.rawValue).font(.system(size: 37, weight: .semibold, design: .rounded))
                                    }
                                    Spacer()
                                    if page == .home || page == .agenda || page == .monthly {
                                        Button { editor = .expense(nil) } label: { Label(page == .monthly ? "Gasto fixo" : "Gasto", systemImage: "plus") }.buttonStyle(FinanceButtonStyle(appearance: .primary))
                                    }
                                }
                                content(wide: geo.size.width - (rail ? Self.sidebarWidth : 0) >= 680)
                            }.padding(geo.size.width > 680 ? 30 : 17).frame(maxWidth: 1220)
                        }
                        .id(page)
                        .transition(reduceMotion ? .identity : .push(from: forward ? .trailing : .leading))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .clipped()
                    .safeAreaInset(edge: .bottom) {
                        if !rail {
                            HStack { ForEach(Page.allCases, id: \.self) { item in nav(item, tall: true) } }
                                .padding(6).background(.regularMaterial, in: Capsule()).padding(.horizontal, 12).padding(.bottom, 4)
                        }
                    }
                }
            }
        }
        .buttonStyle(FinanceButtonStyle())
        .sheet(item: $editor) { item in EntryEditor(mode: item, startMonthly: page == .monthly).environmentObject(store) }
        .sheet(item: $report) { selection in
            ReportSheet(report: selection).environmentObject(store)
        }
        .confirmationDialog(removing?.repeatsMonthly == true ? "Encerrar este gasto mensal?" : "Excluir este gasto?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { e in
            Button("Excluir " + e.title, role: .destructive) { store.removeExpense(e) }
            Button("Cancelar", role: .cancel) { }
        } message: { item in
            Text(item.repeatsMonthly ? "A cobrança sai deste mês e dos próximos. Os meses anteriores continuam no histórico." : "Este lançamento será excluído.")
        }
        .alert("Jphinance", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) { Button("OK") { store.message = nil } } message: { Text(store.message ?? "") }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await store.sync()
                do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
            }
        }
    }
    func nav(_ item: Page, tall: Bool) -> some View {
        Button { select(item) } label: {
            Group {
                if tall {
                    VStack(spacing: 3) { Image(systemName: item.icon); Text(item.rawValue).font(.caption2) }
                } else { Label(item.rawValue, systemImage: item.icon) }
            }.frame(maxWidth: .infinity, minHeight: 43, alignment: tall ? .center : .leading)
            .padding(.horizontal, tall ? 1 : 10)
            .background(page == item ? Color.mintLeaf.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 16))
            .foregroundStyle(page == item ? Color.mintLeaf : Color.primary.opacity(0.75))
        }.buttonStyle(FinanceButtonStyle(appearance: .navigation))
    }
    @ViewBuilder func content(wide: Bool) -> some View {
        switch page {
        case .home:
            summaryTiles(for: Date(), wide: wide)
            if wide {
                HStack(alignment: .top, spacing: 18) { VStack(spacing: 18) { hero; savingsSummary; goalCard }; VStack(spacing: 18) { recent; categories } }
            } else { hero; savingsSummary; recent; goalCard; categories }
        case .agenda:
            summaryTiles(for: date, wide: wide)
            if wide { HStack(alignment: .top, spacing: 18) { picker; journal } } else { picker; journal }
        case .monthly:
            monthlyCards
        case .goal:
            if wide { EqualHeightColumns(spacing: 18) { goalCard; advice } } else { goalCard; advice }
        case .savings:
            SavingsPage()
        case .settings:
            settings(wide: wide)
        }
    }
    var savingsSummary: some View {
        SavingsSummary { select(.savings) }
    }
    var hero: some View {
        VStack(alignment: .leading, spacing: 17) {
            Label("Disponível no mês", systemImage: "wallet.pass").font(.subheadline.weight(.medium))
            Text(money(store.budget - spent)).font(.system(size: 42, weight: .semibold, design: .rounded)).minimumScaleFactor(0.48).lineLimit(1).monospacedDigit()
            ProgressView(value: min(1, Double(spent)/Double(max(1,store.budget)))).tint(.mintLeaf)
            HStack { metric("Orçamento", money(store.budget)); Spacer(); metric("Gastos", money(spent)) }
            Button("Ajustar orçamento") { editor = .budget }
        }.foregroundStyle(.white).padding(22).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: [Color.pine, Color.pine.opacity(0.84), Color.pine], startPoint: .bottomLeading, endPoint: .topTrailing)
                ZStack { ForEach(0..<5) { i in Ellipse().stroke(Color.mintLeaf.opacity(0.16), lineWidth: 1).frame(width: CGFloat(130+i*17), height: CGFloat(95+i*13)) } }
                    .rotationEffect(.degrees(-38)).offset(x: 66, y: -46).accessibilityHidden(true)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 26)).overlay(RoundedRectangle(cornerRadius: 26).stroke(.white.opacity(0.13)))
    }
    func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(label).foregroundStyle(.secondary).font(.caption); Text(value).font(.headline).monospacedDigit() }
    }
    var recent: some View {
        Panel { Text("Últimos gastos").font(.title3.bold())
            if store.latestEntries.isEmpty { Text("Seus lançamentos aparecem aqui.").foregroundStyle(.secondary) }
            ForEach(store.latestEntries, id: \.occurrenceKey) { e in row(e) }
            Button("Abrir agenda") { select(.agenda) }
        }
    }
    private func expenseActions(_ expense: Expense) -> some View {
        VStack(spacing: 6) {
            Button { editor = .expense(expense) } label: {
                Label("Editar", systemImage: "pencil").frame(width: 70, height: 18)
            }
            Button(role: .destructive) { removing = expense } label: {
                Label("Excluir", systemImage: "trash").foregroundStyle(.red).frame(width: 70, height: 18)
            }
        }
        .disabled(expense.endsBefore != nil)
    }

    func row(_ e: Expense) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(e.title).font(.body.weight(.medium)).lineLimit(2).help(e.title)
                Text(e.date, format: .dateTime.day().month().year()).font(.caption).foregroundStyle(.secondary)
                Text(money(e.cents)).font(.subheadline.monospacedDigit())
            }
            Spacer(minLength: 4)
            expenseActions(e)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 86)
    }
    var categories: some View {
        var totals: [Category: Int] = [:]
        for expense in monthRows {
            totals[expense.category, default: 0] += expense.cents
        }
        let ranked: [Category] = totals.keys.sorted { a, b in
            let first: Int = totals[a] ?? 0
            let second: Int = totals[b] ?? 0
            if first == second { return a.rawValue < b.rawValue }
            return first > second
        }
        return Panel { Text("Por categoria").font(.title3.bold())
            if totals.isEmpty { Text("Registre um gasto para ver a distribuição do mês.").foregroundStyle(.secondary) }
            ForEach(ranked, id: \.self) { cat in
                HStack { Label(cat.label, systemImage: cat.symbol); Spacer(); Text(money(totals[cat, default: 0])) }
                ProgressView(value: Double(totals[cat, default: 0])/Double(max(1, spent))).tint(.mintLeaf)
            }
        }
    }
    var picker: some View {
        AgendaCalendar(date: $date, wholeMonth: $wholeMonth, entries: store.entries(in: date))
    }
    var journal: some View {
        let items = store.entries(in: date).filter { wholeMonth || BookDate.stamp($0.date) == BookDate.stamp(date) }
        return Panel {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Lançamentos").font(.title3.bold())
                    if wholeMonth { Text(date, format: .dateTime.month(.wide).year()).foregroundStyle(.secondary) }
                    else { Text(date, format: .dateTime.day().month(.wide)).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(money(items.reduce(0) { $0 + $1.cents })).font(.headline.monospacedDigit())
            }
            Divider()
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "list.bullet.rectangle").font(.title2).foregroundStyle(Color.mintLeaf)
                    Text("Nenhum gasto neste período.").foregroundStyle(.secondary)
                    Button("Registrar gasto") { editor = .expense(nil) }
                }.padding(.vertical, 10)
            }
            ForEach(items) { e in row(e) }
        }
    }
    func summaryTiles(for selected: Date, wide: Bool) -> some View {
        let items = store.entries(in: selected)
        let total = items.reduce(0) { $0 + $1.cents }
        let fixed = items.filter { $0.repeatsMonthly }.reduce(0) { $0 + $1.cents }
        let previous = store.entries(in: BookDate.shift(selected, by: -1)).reduce(0) { $0 + $1.cents }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: wide ? 3 : 1)
        return LazyVGrid(columns: columns, spacing: 12) {
            reportTile(.fixed, amount: fixed, month: selected)
            reportTile(.total, amount: total, month: selected)
            reportTile(.difference, amount: total - previous, month: selected)
        }
    }
    func reportTile(_ kind: ReportKind, amount: Int, month: Date) -> some View {
        Button { report = ExpenseReport(kind: kind, month: month) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack { Image(systemName: kind.icon).foregroundStyle(Color.mintLeaf); Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                Text(kind.rawValue).font(.subheadline.weight(.medium))
                Text((kind == .difference && amount > 0 ? "+" : "") + money(amount))
                    .font(.title2.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                if kind == .difference { Text("Em relação ao mês anterior").font(.caption).foregroundStyle(.secondary) }
                else { Text(month, format: .dateTime.month(.wide).year()).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(FinanceGlass(radius: 18))
        }.buttonStyle(FinanceButtonStyle(appearance: .navigation))
    }
    var monthlyCards: some View {
        let active = store.activeMonthly
        let now = Date()
        return VStack(alignment: .leading, spacing: 18) {
            HStack { Text("Total deste mês").foregroundStyle(.secondary); Spacer()
                Text(money(monthRows.filter { $0.repeatsMonthly }.reduce(0) { $0 + $1.cents })).font(.title2.bold().monospacedDigit())
            }
            if active.isEmpty {
                Panel { Label("Nenhum gasto fixo cadastrado", systemImage: "repeat").font(.headline)
                    Text("Cadastre uma cobrança e ela aparecerá na agenda de cada mês.").foregroundStyle(.secondary)
                    Button("Adicionar gasto fixo") { editor = .expense(nil) }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16)], spacing: 16) {
                ForEach(active) { e in
                    Panel {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(e.title, systemImage: "repeat").font(.headline).lineLimit(2).help(e.title)
                                Text(e.category.label).font(.caption).foregroundStyle(.secondary)
                                Text(money(e.cents)).font(.headline.monospacedDigit())
                                if let rate = e.rate(in: BookDate.month(e.date)) {
                                    Text("Todo mês, dia " + String(rate.day)).font(.caption)
                                }
                                if BookDate.month(e.date) > BookDate.month(now) {
                                    Text("Início: " + e.date.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "pt_BR")))).font(.caption)
                                }
                            }
                            Spacer(minLength: 4)
                            expenseActions(e)
                        }
                        .frame(height: 108)

                    }
                }
            }
        }
    }
    var goalCard: some View {
        Panel(fillHeight: page == .goal) { Label("Minha meta", systemImage: "scope").foregroundStyle(Color.mintLeaf)
            if let g = store.goal {
                Text(g.title).font(.title2.bold())
                if let notes = g.notes, !notes.isEmpty { Text(notes).fixedSize(horizontal: false, vertical: true) }
                Text(g.deadline, format: .dateTime.day().month(.wide).year()).foregroundStyle(.secondary)
                ProgressView(value: min(1, Double(g.saved)/Double(max(1,g.target)))).tint(.mintLeaf)
                HStack { metric("Guardado",money(g.saved)); Spacer(); metric("Objetivo",money(g.target)) }
                Divider()
                FundActions(balance: g.saved, deposit: { goalMovement = .deposit }, withdraw: { goalMovement = .withdraw },
                            edit: { editor = .goal }, remove: { confirmingGoalRemoval = true })
                    .sheet(item: $goalMovement) { action in
                        MovementEditor(action: action, destination: .goal).environmentObject(store)
                    }
                        .confirmationDialog("Excluir esta meta?", isPresented: $confirmingGoalRemoval, titleVisibility: .visible) {
                            Button("Excluir meta", role: .destructive) { store.set("goal", .deleted) }
                            Button("Cancelar", role: .cancel) {}
                        } message: { Text("O objetivo e seu progresso serão removidos. O saldo das caixinhas é independente.") }
            } else { Text("Quanto você quer guardar?").font(.title3.bold()); Button("Criar meta") { editor = .goal } }
        }
    }
    @ViewBuilder var advice: some View {
        if let g = store.goal {
            let p = Plan(goal: g, budget: store.budget, expenses: monthRows)
            Panel(fillHeight: true) { Text("Plano de economia").font(.title3.bold())
                if p.remaining == 0 { Text("Meta alcançada.") }
                else if p.expired { Text("O prazo terminou. Atualize a data para recalcular.") }
                else {
                    metric("Falta guardar",money(p.remaining)); metric("Média mensal necessária",money(p.average))
                    if store.budget == 0 { Button("Definir orçamento") { editor = .budget } }
                    else {
                        Text("Reserve " + money(p.now) + " neste mês.")
                        if p.months > 1 { Text("Nos meses seguintes, reserve " + money(p.future) + " por mês.")
                            if !p.cuts.isEmpty { Text("Reduções mensais sugeridas").font(.headline)
                                ForEach(p.cuts.indices, id: \.self) { i in HStack { Text(p.cuts[i].0.label); Spacer(); Text(money(p.cuts[i].1)) } }
                            }
                        }
                        if p.shortage > 0 { Text("A meta não cabe no orçamento projetado. Faltam " + money(p.shortage) + (p.months > 1 ? " por mês, mesmo com os cortes." : " até o prazo.")) }
                        Text("Projeção baseada nos gastos registrados neste mês. Os gastos fixos ficam fora dos cortes.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
    @ViewBuilder private func settings(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard("Aparência", icon: "paintpalette") {
                Text("Escolha a paleta do aplicativo.").foregroundStyle(.secondary)
                SettingsActions {
                    ForEach(AppTheme.allCases, id: \.self) { option in
                        Button(option.title) { theme = option.rawValue }
                            .buttonStyle(SettingsButtonStyle(primary: theme == option.rawValue))
                    }
                }
            }
            if let api = store.cloudAPI {
                settingsRow(wide: wide) {
                    CloudSettings(api: api)
                    BackupSettings()
                }
            }
            settingsRow(wide: wide) {
                budgetCard
                syncCard
            }
            if store.cloudAPI == nil { BackupSettings() }
        }
    }

    private func settingsRow<Content: View>(
        wide: Bool, @ViewBuilder content: () -> Content
    ) -> some View {
        let layout = wide
            ? AnyLayout(EqualHeightColumns(spacing: 16))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        return layout { content() }
    }

    private var budgetCard: some View {
        SettingsCard("Orçamento mensal", icon: "wallet.pass") {
            Text(money(store.budget))
                .font(.system(size: 29, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .accessibilityLabel("Orçamento de " + money(store.budget))
            Spacer(minLength: 0)
            SettingsActions {
                Button("Editar orçamento") { editor = .budget }
            }
        }
    }

    @State private var changingSyncLink = false

    private var syncCard: some View {
        SettingsCard("Sincronização", icon: "arrow.triangle.2.circlepath") {
            if let cloud = store.cloud {
                CloudSyncSettings(cloud: cloud)
            } else {
                Text(store.status).foregroundStyle(.secondary)
                if !store.connected || changingSyncLink {
                    Text("Use o mesmo link privado nos aparelhos que deseja conectar.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    SecureField("Link privado", text: $link).textFieldStyle(.roundedBorder)
                }
                Spacer(minLength: 0)
                SettingsActions {
                    if !store.connected || changingSyncLink {
                        Button(pairing ? "Conectando…" : "Conectar") {
                            pairing = true
                            Task {
                                defer { pairing = false }
                                if await store.pair(link) {
                                    link = ""
                                    changingSyncLink = false
                                }
                            }
                        }
                        .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pairing)
                        if store.connected {
                            Button("Cancelar") { changingSyncLink = false; link = "" }.disabled(pairing)
                        }
                    } else {
                        Button("Sincronizar agora") { Task { await store.sync() } }
                        Button("Trocar link privado") { changingSyncLink = true }
                    }
                }
            }
        }
    }
}
