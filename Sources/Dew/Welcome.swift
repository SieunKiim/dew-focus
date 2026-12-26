import AppKit
import SwiftUI
import DewCore

/// Stays available while the user visits each of the two macOS privacy panes.
struct Welcome: View {
    @ObservedObject var session: Session
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var checking = true
    @State private var revision = 0
    private let water = Color(red: 0.03, green: 0.57, blue: 0.67)
    private var ready: Bool { session.permissionsReady && !checking }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                DewBadge(icon: session.icon).foregroundStyle(water)
                    .frame(width: 48, height: 48).background(water.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dew 시작하기").font(.title2.bold())
                    Text(ready ? "물결을 받을 앱을 선택하세요." : "두 권한을 모두 허용하면 Dew를 사용할 수 있어요.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(session.permissionCount) / 2").font(.headline.monospacedDigit()).foregroundStyle(water)
            }
            ProgressView(value: Double(session.permissionCount), total: 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    screen
                    Divider()
                    storage
                    if ready {
                        Divider()
                        AppPicker(session: session, listHeight: 132)
                        Toggle("기본 배너 가리기", isOn: $session.coverBanners).disabled(session.busy)
                        Text("배너가 뜨면 화면 오른쪽 위를 잠시 캡처해 배경으로 덮어요. 내용이 잠깐 보일 수 있어요.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Mac 알림 설정 열기") { settings("com.apple.Notifications-Settings.extension") }
                            .buttonStyle(.link)
                    } else if !checking {
                        Divider()
                        Text("설정에서 돌아오면 자동으로 확인해요. 허용한 뒤에도 반영되지 않으면 Dew를 종료하고 다시 열어 주세요.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 3).padding(.vertical, 4)
            }
            Divider()
            if let message = session.message { Text(message).font(.callout) }
            HStack {
                Button("Dew 종료") { NSApp.terminate(nil) }.disabled(session.busy)
                Spacer()
                Button("다시 확인") { revision += 1 }.disabled(checking || session.busy)
                Button(session.enabled ? "완료" : checking || session.busy ? "확인 중…" : "Dew 시작") {
                    if session.enabled { finish(); return }
                    session.begin(didStart: finish)
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.busy || !ready)
            }
        }
        .toggleStyle(.switch).tint(water)
        .padding(.horizontal, 26).padding(.top, 36).padding(.bottom, 22)
        .frame(width: 484, height: 636)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if (note.object as? NSWindow)?.identifier == NSUserInterfaceItemIdentifier("DewSetup") {
                revision += 1
            }
        }
        .task(id: revision) {
            checking = true
            let authorized = await session.checkPermissions()
            guard !Task.isCancelled else { return }
            if authorized { session.load() }
            checking = false
        }
    }

    private func heading(_ text: String, icon: String, granted: Bool) -> some View {
        HStack {
            Label(text, systemImage: icon).font(.headline)
            Spacer()
            if checking { ProgressView().controlSize(.small) }
            else if granted { Label("준비 완료", systemImage: "checkmark.circle.fill").foregroundStyle(water) }
            else { Text("확인 필요").foregroundStyle(.orange) }
        }
    }

    private var screen: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading("화면 기록", icon: "water.waves", granted: session.canCapture)
            Text("물결을 그리거나 배너를 가릴 때 화면 오른쪽 위를 사용해요. 화면을 저장하거나 전송하지 않아요.")
                .foregroundStyle(.secondary)
            if reduced { Text("동작 줄이기에서는 물결 대신 빛이 떠요. 배너 가리기에는 화면 기록을 사용해요.") }
            if !checking && !session.canCapture {
                Button("화면 기록 권한 허용하기", action: session.requestCapture)
                    .buttonStyle(.borderedProminent)
            }
        }.font(.callout)
    }

    private var storage: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading("전체 디스크 접근 권한", icon: "bell", granted: session.storageReady)
            if session.storageReady || checking {
                Text("알림 본문은 읽거나 저장하지 않아요.").foregroundStyle(.secondary)
            } else if session.storageError == .busy {
                Text("알림 저장소가 사용 중이에요. 잠시 후 다시 확인하세요.")
            } else if session.storageError == .schema {
                Text("현재 macOS의 알림 저장소 형식을 지원하지 않아요.")
            } else {
                Text("이 권한은 다른 개인 파일에도 접근할 수 있어요. Dew는 알림의 앱 ID, 행 번호와 시각만 조회해요.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("전체 디스크 접근 권한 열기") { settings("com.apple.preference.security?Privacy_AllFiles") }
                    Button("Finder에서 Dew 보기") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }
                Text("설정 목록에 Dew.app을 추가하고 켜세요. 아래 항목을 목록에 끌어 놓아도 돼요.")
                Label("Dew.app", systemImage: "drop.fill")
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(water.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
            }
        }.font(.callout)
    }

    private func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
}
