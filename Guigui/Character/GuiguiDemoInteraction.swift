#if DEBUG
import SwiftUI

/// Standalone local scenes. No store, account or conversation writes.
struct GuiguiDemoInteraction: View {
    @StateObject private var voice = GuiguiDemoVoice()
    @StateObject private var dictation = GuiguiDictation()
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var phase: DemoPhase = .idle
    @State private var vital = true
    @State private var sound = true
    @State private var showHelp = false
    @State private var expanded = false
    @State private var draft = ""
    @State private var question = ""
    @State private var playback: Task<Void, Never>?

    private var accent: Color {
        vital ? Color(red: 0.95, green: 0.82, blue: 0.58) : Color(red: 0.62, green: 0.83, blue: 0.96)
    }

    private var sample: String {
        vital ? "我想开始，又怕太急，怎么办？" : "宜静，就什么都不做吗？"
    }

    private var reply: String {
        vital ? "别急着一步到位。先写下开头那一句，读给自己听听。觉得顺了，再接着写。"
              : "先别急着下结论。把心里最乱的三件事写下来，等一等，再看哪件最要紧。"
    }

    private var answering: Bool { [.speaking, .reading, .done].contains(phase) }
    private var compact: Bool { answering && !expanded }

    private var stagePhase: DemoPhase {
        if dictation.isRecording { return .listening }
        if expanded && phase != .speaking { return .idle }
        return phase
    }

    var body: some View {
        GeometryReader { geometry in
            let small = geometry.size.height < 670
            VStack(spacing: 0) {
                toolbar
                if !compact {
                    summary(small: small)
                        .transition(.opacity)
                }
                GuiguiDemoStage(phase: stagePhase, vital: vital, voice: voice, compact: compact) { line in
                    if sound && stagePhase == .idle && !dictation.isActive { voice.speak(line) }
                }
                    .background { sky }
                    .frame(height: compact ? min(244, geometry.size.height * 0.32) : nil)
                    .simultaneousGesture(DragGesture(minimumDistance: 35).onEnded { gesture in
                        let delta = gesture.translation
                        guard answering, abs(delta.height) > max(58, abs(delta.width) * 1.5) else { return }
                        if delta.height > 0 { expanded = true } else { collapse() }
                    })
                    .overlay(alignment: .bottomTrailing) {
                        if compact {
                            Button {
                                expanded = true
                            } label: {
                                Label("展开", systemImage: "arrow.up.left.and.arrow.down.right")
                                    .font(.footnote).padding(12)
                            }
                            .accessibilityIdentifier("demo.expand")
                        }
                    }
                if compact {
                    conversation
                } else if expanded {
                    Button { collapse() } label: {
                        Label("返回对话", systemImage: "chevron.up")
                            .frame(maxWidth: .infinity, minHeight: 54)
                    }.accessibilityIdentifier("demo.collapse")
                } else {
                    controls
                }
            }
            .animation(reduced ? nil : .easeInOut(duration: 0.36), value: compact)
            .animation(reduced ? nil : .easeInOut(duration: 0.4), value: vital)
            .padding(.horizontal, small ? 16 : 21)
            .padding(.bottom, small ? 6 : 15)
        }
        .foregroundStyle(GuiguiStyle.ivory)
        .buttonStyle(.plain)
        .background(Color(red: 0.016, green: 0.033, blue: 0.061).ignoresSafeArea())
        .sheet(isPresented: $showHelp) { instructions }
        .alert("使用 Apple 联网听写？", isPresented: $dictation.needsNetworkConsent) {
            Button("取消", role: .cancel) { dictation.cancel() }
            Button("继续") { dictation.confirmNetwork() }
        } message: { Text("此设备不支持本机中文识别。继续后，语音会发给 Apple 转成文字。") }
        .onChange(of: scene) { _, value in if value == .background { reset() } }
        .onChange(of: voice.speaking) { _, speaking in
            if !speaking && phase == .speaking { phase = .done }
        }
        .onDisappear { reset() }
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            Text("癸癸").font(.system(size: 22, weight: .medium, design: .serif)).tracking(3)
            Text("互动体验").font(.caption).tracking(1).padding(.leading, 9).foregroundStyle(GuiguiStyle.secondary)
            Spacer()
            Button {
                sound.toggle()
                if !sound { voice.stop() }
                else if answering { narrate() }
            } label: {
                Image(systemName: sound ? "speaker.wave.2" : "speaker.slash").frame(width: 44, height: 44)
            }
            .accessibilityLabel(sound ? "静音" : "开启声音")
            .accessibilityIdentifier("demo.sound")
            Button { showHelp = true } label: {
                Image(systemName: "questionmark.circle").frame(width: 40, height: 44)
            }.accessibilityLabel("怎么玩")
        }
        .font(.system(size: 18, weight: .light))
    }

    private func summary(small: Bool) -> some View {
        VStack(spacing: small ? 4 : 12) {
            HStack(spacing: 20) {
                Text(vital ? "宜动" : "宜静")
                Image(systemName: "sparkle").font(.system(size: 11)).foregroundStyle(accent)
                Text(vital ? "清八成" : "清三成").foregroundStyle(accent)
            }.font(.custom("GuiguiXingkai-Regular", fixedSize: small ? 32 : 42))
            HStack(spacing: 8) {
                period(false)
                period(true)
            }
            .disabled(phase != .idle || dictation.isActive)
        }
        .padding(.top, small ? 4 : 18)
    }

    private func period(_ active: Bool) -> some View {
        let selected = active == vital
        return Button {
            if vital != active { voice.stop(); vital = active }
        } label: {
            Label(active ? "癸卯时" : "辛亥时", systemImage: active ? "sunrise" : "moon.stars")
                .font(.subheadline)
                .foregroundStyle(selected ? accent : GuiguiStyle.secondary)
                .frame(width: 106, height: 34)
                .background(selected ? accent.opacity(0.12) : .clear, in: Capsule())
                .overlay(Capsule().stroke(selected ? accent.opacity(0.57) : .white.opacity(0.14), lineWidth: 0.7))
                .frame(height: 44)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(active ? "demo.active" : "demo.still")
    }

    private var sky: some View {
        GeometryReader { proxy in
            let d = min(proxy.size.width * 0.98, proxy.size.height * 0.84)
            ZStack {
                RadialGradient(colors: [Color(red: 0.095, green: 0.17, blue: 0.28), .clear],
                               center: .center, startRadius: 0, endRadius: d * 0.68)
                    .frame(width: d * 1.4, height: d * 1.4)
                Canvas { ctx, size in
                    let bounds = CGRect(origin: .zero, size: size)
                    ctx.stroke(Path(ellipseIn: bounds), with: .color(accent.opacity(0.18)), lineWidth: 0.6)
                    ctx.stroke(Path(ellipseIn: bounds.insetBy(dx: 8, dy: 8)), with: .color(accent.opacity(0.25)),
                               style: StrokeStyle(lineWidth: 1, dash: [1, 6]))
                    for i in 0..<54 {
                        let a = Double(i) * 2.40
                        let r = d * (0.30 + 0.27 * abs(sin(Double(i)*6.1)))
                        let x = d / 2 + r * cos(a), y = d / 2 + r * sin(a)
                        let k = i.isMultiple(of: 8) ? 2.6 : 1.25
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: k, height: k)), with: .color(accent.opacity(k * 0.25)))
                    }
                }
                .frame(width: d, height: d)
                ForEach([0.6, 2.74, 4.08], id: \.self) { angle in
                    Image(systemName: "sparkle").font(.system(size: compact ? 8 : 12))
                        .foregroundStyle(accent).offset(x: d * 0.50 * cos(angle), y: d * 0.50 * sin(angle))
                }
            }
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if phase == .idle {
                if let status = dictation.status {
                    HStack {
                        Text(status).lineLimit(2)
                        if !dictation.isActive {
                            Button("关闭") { dictation.dismissStatus() }.foregroundStyle(accent)
                        }
                    }
                } else {
                    Text("滑动看她跟随　·　摸头　·　戳脸　·　拉发梢")
                        .lineLimit(1).minimumScaleFactor(0.78)
                }
                HStack(spacing: 10) {
                    Button { play() } label: {
                        HStack(spacing: 11) {
                            Image(systemName: "play.circle.fill").font(.system(size: 30)).foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(draft.isEmpty ? "示例对话" : "听示例回答").font(.caption).foregroundStyle(accent)
                                Text(draft.isEmpty ? sample : draft)
                                    .font(.subheadline).foregroundStyle(GuiguiStyle.ivory)
                                    .lineLimit(2).minimumScaleFactor(0.8)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 72)
                        .background(.white.opacity(0.063), in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.13), lineWidth: 0.8))
                    }.disabled(dictation.isActive).accessibilityIdentifier("demo.sample")
                    Button {
                        if !dictation.isActive { voice.stop(); draft = "" }
                        dictation.toggle(draft: $draft)
                    } label: {
                        Image(systemName: dictation.isActive ? "stop.fill" : "mic")
                            .font(.system(size: 21)).foregroundStyle(accent)
                            .frame(width: 49, height: 49).background(accent.opacity(0.12), in: Circle())
                    }.accessibilityLabel(dictation.isActive ? "停止听写" : "体验语音听写")
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: phase == .listening ? "waveform" : phase == .thinking ? "ellipsis" : "book.pages")
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduced)
                    Text(phase == .listening ? "癸癸在听" : phase == .thinking ? "翻阅典籍中" : "找到了《道德经》第十五章")
                    Spacer()
                    Button("取消", action: reset).frame(height: 44).accessibilityIdentifier("demo.cancel")
                }.foregroundStyle(accent)
                Text(question).font(.body).foregroundStyle(GuiguiStyle.ivory).lineLimit(2).frame(minHeight: 45)
            }
        }
        .font(.footnote)
        .foregroundStyle(GuiguiStyle.secondary)
        .frame(minHeight: 106)
    }

    private var conversation: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(question).font(.subheadline)
                        .padding(.horizontal, 15).padding(.vertical, 12)
                        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 17))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text(phase == .speaking ? voice.spoken : reply)
                        .lineSpacing(7).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("demo.reply")
                    if phase != .speaking {
                        Button {
                            phase = phase == .reading ? .done : .reading
                        } label: {
                            HStack {
                                Image(systemName: "book")
                                Text("出处 ·《道德经》第十五章")
                                Image(systemName: phase == .reading ? "chevron.up" : "chevron.down")
                            }.foregroundStyle(accent).font(.subheadline).frame(minHeight: 44)
                        }.accessibilityIdentifier("demo.source")
                        if phase == .reading {
                            Text("孰能浊以静之徐清？\n孰能安以久动之徐生？")
                                .font(.system(size: 19, design: .serif)).lineSpacing(10)
                                .padding(17).frame(maxWidth: .infinity, alignment: .leading)
                                .background(accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }.padding(.top, 10)
            }
            HStack {
                Button { reset() } label: {
                    Label("再试一次", systemImage: "arrow.counterclockwise").frame(height: 44)
                }.accessibilityIdentifier("demo.reset")
                Spacer()
                Button {
                    if voice.speaking { voice.stop() }
                    else { sound = true; narrate() }
                } label: {
                    Label(voice.speaking ? "停止朗读" : "朗读回答", systemImage: voice.speaking ? "stop" : "waveform")
                        .frame(height: 44)
                }.foregroundStyle(accent)
            }.font(.subheadline)
        }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("和癸癸玩一会儿").font(.title2.weight(.medium))
            Label("按住身旁空白处来回滑，看看她的眼睛。倾斜手机，头发也会跟着摆。", systemImage: "hand.draw")
            Label("揉一揉头顶，连戳两下脸颊，再拉住发梢松手。", systemImage: "hand.tap")
            Label("切换两个示例时辰，听她回答，再展开出处一起读。", systemImage: "book")
            Text("这里用两段预设问答演示动作。麦克风可体验听写和倾听反应，回答按所选时辰播放。内容不会写入账号。")
                .font(.footnote).foregroundStyle(.secondary)
            Button("知道了") { showHelp = false }.frame(maxWidth: .infinity, minHeight: 44)
        }.padding(24).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    private func play() {
        voice.stop()
        dictation.dismissStatus()
        let input = draft.isEmpty ? sample : draft
        question = ""
        phase = .listening
        playback = Task { @MainActor in
            for character in input.prefix(52) {
                try? await Task.sleep(for: .milliseconds(2000 / min(52, input.count)))
                guard !Task.isCancelled else { return }
                question.append(character)
            }
            question = input
            for (state, duration) in [(DemoPhase.listening, 500), (.thinking, 1450), (.found, 1000)] {
                phase = state
                try? await Task.sleep(for: .milliseconds(duration))
                guard !Task.isCancelled else { return }
            }
            if sound { narrate() } else { phase = .done }
        }
    }

    private func collapse() {
        if phase != .speaking { voice.stop() }
        expanded = false
    }

    private func narrate() {
        voice.speak(reply)
        phase = voice.speaking ? .speaking : .done
    }

    private func reset() {
        playback?.cancel()
        phase = .idle
        expanded = false
        dictation.discard()
        voice.stop()
        draft = ""
    }
}
#endif
