import AppKit
import SwiftUI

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
                    .labelsHidden().disabled(session.busy)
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
            Text(session.automatic ? "집중 모드 · 단축어 연동" : "배너를 숨기려면 집중 모드를 직접 켜세요.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var setup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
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
                Text("허용한 앱과 사람이 없는 집중 모드를 만들고 시간 지정 알림 등 예외를 끄세요. 단축어 앱에서 ‘Dew On’은 이 모드 켜기, ‘Dew Off’는 끄기로 설정하세요. 연동을 끄면 직접 전환해야 해요.")
                Button("집중 모드 설정") { openSettings("com.apple.Focus-Settings.extension") }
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

    var body: some View {
        let groups = session.selection.groups(in: session.apps, matching: query)
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("물결을 받을 앱").fontWeight(.semibold)
                    Spacer()
                    Button {
                        query = ""
                        proxy.scrollTo("top", anchor: .top)
                    } label: {
                        Label("\(session.selected.count)개 선택", systemImage: "arrow.up.to.line")
                    }
                    .buttonStyle(.borderless).font(.caption)
                    .help("검색을 지우고 목록 맨 위로 이동")
                }
                TextField("앱 검색", text: $query).textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 1).id("top")
                        if groups.isEmpty {
                            Text("앱을 찾을 수 없어요.").foregroundStyle(.secondary).padding()
                        }
                        ForEach(groups) { group in
                            if group.id != "다른 앱" || groups.count > 1 {
                                Text(group.id).font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 5)
                            }
                            ForEach(group.entries) { app in
                                HStack(spacing: 9) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                        .resizable().frame(width: 25, height: 25)
                                    Text(app.name).lineLimit(1)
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
            }
        }
    }
}
