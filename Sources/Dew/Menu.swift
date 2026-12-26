import AppKit
import SwiftUI

private struct DewPowerSwitch: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(Color.gray.opacity(0.45))
                .overlay {
                    Capsule().fill(.tint).opacity(configuration.isOn ? 1 : 0)
                }
                .frame(width: 54, height: 24)
                .overlay {
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 32, height: 20)
                        .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                        .offset(x: configuration.isOn ? 9 : -9)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.17), value: configuration.isOn)
                .opacity(enabled ? 1 : 0.75)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

struct DewMenu: View {
    @ObservedObject var session: Session
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let water = Color(red: 0.03, green: 0.62, blue: 0.73)

    var body: some View {
        VStack(spacing: 13) {
            HStack(spacing: 10) {
                DewBadge(icon: session.icon).foregroundStyle(water)
                    .frame(width: 38, height: 38).background(water.opacity(0.11), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dew").font(.system(size: 19, weight: .semibold, design: .rounded))
                    Text(session.status)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Dew", isOn: Binding(get: { session.switchIsOn }, set: session.setEnabled))
                    .toggleStyle(DewPowerSwitch())
                    .disabled(session.busy)
            }
            if let message = session.message {
                VStack(alignment: .leading, spacing: 5) {
                    Text(message).font(.callout)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            }
            Divider()
            if let id = session.sampleID {
                SampleView(onDrop: session.icon.drop).id(id).frame(width: 300, height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                Text("샘플 화면 · 내 화면은 사용하지 않아요.").font(.caption).foregroundStyle(.secondary)
            } else {
                if session.settings { setup } else { applications }
                if reduced {
                    Text("동작 줄이기 사용 중 · 은은한 빛으로 알려요.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack {
                if session.sampleID != nil {
                    Button("돌아가기") { session.sampleID = nil }
                    Spacer()
                    Button("다시 보기") { session.sampleID = UUID() }
                } else {
                    Button { session.settings.toggle() } label: {
                        Label(session.settings ? "앱 선택" : "설정", systemImage: session.settings ? "chevron.left" : "gearshape")
                    }
                    Spacer()
                    if reduced {
                        Button("빛 미리보기") { session.preview() }
                    } else {
                        Button("내 화면에서 보기") { session.preview() }
                    }
                    Spacer()
                    Button("종료") { NSApp.terminate(nil) }.disabled(session.busy)
                }
            }.buttonStyle(.borderless)
        }
        .toggleStyle(.switch).tint(water)
        .padding(18).frame(width: 338)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var applications: some View {
        VStack(alignment: .leading, spacing: 10) {
            AppPicker(session: session, listHeight: session.message != nil ? 155 : 225).id(session.menuOpening)
            HStack {
                Text(session.coverStatus ?? (session.coverBanners ? "켜면 기본 배너 가리기 · 실험 중" : "기본 배너 가리기 꺼짐"))
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("배너 설정") { session.settings = true }.buttonStyle(.borderless)
            }.font(.caption)
        }
    }

    private var setup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("기본 배너 가리기", isOn: $session.coverBanners)
                    .disabled(session.busy)
                Text("시스템 배너가 뜨면 화면 오른쪽 위를 배경으로 덮어요. 배너가 잠깐 보이거나 아래 버튼이 눌릴 수 있어요. 소리와 알림 센터 기록은 유지돼요.")
                if let status = session.coverStatus { Text(status).foregroundStyle(.secondary) }
                Divider()
                Text("앱별 배너 설정").font(.headline)
                Text("Mac 알림 설정에서 앱별로 ‘데스크탑’을 끄고 ‘알림 센터’는 켜 두세요. 이 설정은 Dew를 꺼도 유지돼요.")
                Button("Mac 알림 설정 열기") { openSettings("com.apple.Notifications-Settings.extension") }
                Text("iPhone 알림은 ‘iPhone으로부터의 알림 허용’에서 확인하세요. 표시 위치를 고를 수 없다면 아래 단축어 연동을 사용하세요.")
                    .foregroundStyle(.secondary)
                Divider()
                if let status = session.signalStatus {
                    Text(status).lineLimit(2).foregroundStyle(.secondary)
                }
                Button("초기 설정 및 권한 확인", action: session.openSetup)
                if let status = session.waterStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                if !reduced {
                    Button("굴절 샘플 보기") { session.sampleID = UUID() }
                }
                Divider()
                Toggle("집중 모드 단축어 연동", isOn: $session.automatic)
                    .disabled(session.enabled || session.busy)
                Text("Dew를 켠 동안만 배너를 숨기려면 허용한 앱과 사람이 없는 집중 모드를 만드세요. Dew에서 고른 앱도 허용 목록에서 빼세요. 단축어 앱에 ‘Dew On’은 이 모드 켜기, ‘Dew Off’는 끄기로 만든 뒤 Dew가 꺼져 있을 때 연동을 켜세요.")
                Button("집중 모드 설정") { openSettings("com.apple.Focus-Settings.extension") }
                Button("단축어 열기") { NSWorkspace.shared.open(URL(string: "shortcuts://")!) }
                Divider()
                Button("실제 알림으로 검사") { session.testDelivery() }.disabled(!session.enabled)
                Text(session.testResult ?? "Dew를 켠 뒤 실행하세요. 3초 후 테스트 알림을 보냅니다. 집중 모드 설정에 따라 배너가 보일 수 있어요.")
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: session.message != nil ? 250 : 330)
    }

    private func openSettings(_ path: String) {
        if let url = URL(string: "x-apple.systempreferences:\(path)") { NSWorkspace.shared.open(url) }
    }
}

struct AppPicker: View {
    @ObservedObject var session: Session
    let listHeight: CGFloat
    @State private var query = ""
    @State private var showSources = false
    @State private var sources: [String]?
    @State private var failed = false

    var body: some View {
        let groups = session.selection.groups(in: session.apps, matching: query,
                                              sources: showSources ? sources ?? [] : nil)
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("물결을 받을 앱").fontWeight(.semibold)
                    Spacer()
                    Button {
                        query = ""
                        showSources = false
                        proxy.scrollTo("top", anchor: .top)
                    } label: {
                        Label("\(session.selected.count)개 선택", systemImage: "arrow.up.to.line")
                    }
                    .buttonStyle(.borderless).font(.caption)
                    .help("검색을 지우고 목록 맨 위로 이동")
                }
                HStack {
                    TextField("앱 검색", text: $query).textFieldStyle(.roundedBorder)
                    Button(showSources ? "전체 목록" : "알림에서 찾기") {
                        sources = nil
                        failed = false
                        showSources.toggle()
                    }
                    .buttonStyle(.borderless).font(.callout)
                    .help("Mac에 남아 있는 알림의 앱 식별자만 조회합니다. iPhone에서 온 앱도 포함될 수 있어요.")
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 1).id("top")
                        if showSources && sources == nil && !failed {
                            ProgressView().controlSize(.small).padding()
                        } else if groups.isEmpty {
                            Text(failed && showSources ? "알림 앱 목록을 읽지 못했어요. 권한을 확인하세요." :
                                 showSources ? "일치하는 알림이 없어요. 새 알림을 받은 뒤 다시 찾아보세요." :
                                 "앱을 찾을 수 없어요. ‘알림에서 찾기’를 눌러 보세요.")
                                .foregroundStyle(.secondary).padding()
                        }
                        ForEach(groups) { group in
                            if group.id != "다른 앱" || groups.count > 1 {
                                Text(group.id).font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 5)
                            }
                            ForEach(group.entries) { app in
                                HStack(spacing: 9) {
                                    if let url = app.url {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                            .resizable().frame(width: 25, height: 25)
                                    } else {
                                        Image(systemName: app.id == AppEntry.instagram ? "iphone" : "bell")
                                            .font(.title3).foregroundStyle(.tint).frame(width: 25)
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(app.name).lineLimit(1).truncationMode(.middle)
                                        if app.id == AppEntry.mirroring {
                                            Text("전달된 알림은 앱별로 선택하세요").font(.caption2).foregroundStyle(.secondary)
                                        } else if showSources && app.name != app.id {
                                            Text(app.id).font(.caption2).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                                        }
                                    }.help(app.id)
                                    Spacer()
                                    Toggle(app.name, isOn: Binding(
                                        get: { session.selected.contains(app.id) },
                                        set: { session.selectApp(app.id, enabled: $0) }
                                    )).labelsHidden().controlSize(.small)
                                }
                                .frame(height: 40).padding(.horizontal, 6)
                                Divider().padding(.leading, 40)
                            }
                        }
                    }
                }
                .frame(height: listHeight)
                .onChange(of: query) { _, _ in proxy.scrollTo("top", anchor: .top) }
                .onChange(of: showSources) { _, _ in proxy.scrollTo("top", anchor: .top) }
                .task(id: showSources) {
                    guard showSources else { return }
                    do {
                        let ids = try await session.notificationSources()
                        if !Task.isCancelled { sources = ids }
                    } catch {
                        if !Task.isCancelled { failed = true }
                    }
                }
            }
        }
    }
}
