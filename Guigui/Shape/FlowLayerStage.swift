import SwiftUI

/// Five counterfactuals: each cell enables only its own time layer in the original model.
struct FlowLayerStage: View {
    let orbit: FlowStore
    @State private var engine = OrbitEngine()
    @State private var focused: Int?
    private let labels = ["大运", "流年", "流月", "流日", "流时"]
    private let ids = ["dayun", "year", "month", "day", "hour"]
    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(focused.map { labels[$0] } ?? "五层流盘").font(GuiguiType.text(.headline, emphasis: true))
                Spacer()
                if focused != nil {
                    Button("返回五窗") { focused = nil }
                        .font(GuiguiType.text(.subheadline)).frame(minHeight: 44)
                        .accessibilityIdentifier("shape.flow.overview")
                }
            }
            if let frame = orbit.frame, let input = orbit.input {
                let pillars = [frame.dayun] + frame.flowPillars
                if let focused {
                    layer(focused, pillars: pillars, input: input, frame: frame, detail: true)
                } else {
                    LazyVGrid(columns: columns, spacing: 9) {
                        ForEach(0..<min(5, pillars.count), id: \.self) { index in
                            Button { focused = index } label: {
                                layer(index, pillars: pillars, input: input, frame: frame, detail: false)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(labels[index] + " " + pillars[index] + "，查看轨迹")
                            .accessibilityIdentifier("shape.flow." + ids[index])
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func layer(_ index: Int, pillars: [String], input: BirthInput,
                                    frame: OrbitFrame, detail: Bool) -> some View {
        if pillars.indices.contains(index) {
            FlowSliceView(engine: engine, input: input, epochMs: frame.epochMs, index: index,
                          label: labels[index], pillar: pillars[index], detail: detail,
                          natal: orbit.natal, projection: orbit.layerProjection)
        }
    }
}

private struct FlowSliceKey: Equatable {
    var input: BirthInput
    var index: Int
    var pillar: String
}

private struct FlowSliceView: View {
    let engine: OrbitEngine
    let input: BirthInput
    let epochMs: Double
    let index: Int
    let label: String
    let pillar: String
    let detail: Bool
    let natal: [Double]
    let projection: OrbitGeometry.Projection
    @State private var loadedKey: FlowSliceKey?
    @State private var snapshot: FlowLayerSnapshot?
    @State private var problem: String?
    @State private var rotation = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    private var key: FlowSliceKey { FlowSliceKey(input: input, index: index, pillar: pillar) }
    private var ready: FlowLayerSnapshot? { loadedKey == key ? snapshot : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(detail ? "单层轨迹" : label).font(GuiguiType.text(.subheadline, emphasis: true))
                Spacer()
                Text(pillar).font(GuiguiType.text(.caption)).foregroundStyle(.secondary)
                if !detail { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
            }
            ZStack {
                if pillar == "未起运" {
                    Text("尚未起运").font(GuiguiType.text(.caption)).foregroundStyle(.secondary)
                } else if let snapshot = ready {
                    TimelineView(.animation(minimumInterval: detail ? 1.0/18.0 : 1, paused: reduceMotion || phase != .active || !detail)) { timeline in
                        Canvas { context, size in
                            let angles = CGSize(width: rotation.width + drag.width, height: rotation.height + drag.height)
                            paint(context: context, size: size, snapshot: snapshot, angles: angles,
                                  time: reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate)
                        }
                    }
                    .accessibilityHidden(true)
                } else if let problem, loadedKey == key {
                    Text(problem).font(GuiguiType.text(.caption)).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: detail ? 268 : 100)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in
                    rotation.width += value.translation.width
                    rotation.height += value.translation.height
                }, including: detail ? .all : .none)
            if detail, let snapshot = ready {
                Text("干支作用").font(GuiguiType.text(.subheadline, emphasis: true))
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(snapshot.links.enumerated()), id: \.offset) { _, link in
                        HStack(spacing: 6) {
                            Circle().fill(flowColor(link.element)).frame(width: 7, height: 7)
                            Text(link.source + " → 本命" + link.target + "（" + link.relation + "）")
                                .font(GuiguiType.text(.footnote))
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("shape.flow.links")
                Text("菱形为流层起点，圆圈为本命落点。").font(GuiguiType.text(.caption)).foregroundStyle(.secondary)
            }
        }
        .padding(detail ? 14 : 9)
        .background(Color(red: 0.045, green: 0.085, blue: 0.12), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.13), lineWidth: 0.8))
        .task(id: key) {
            let requested = key
            guard pillar != "未起运" else { snapshot = nil; problem = nil; return }
            do {
                let next = try await engine.layerSnapshot(input, epochMs: epochMs, index: index, pillar: pillar)
                guard !Task.isCancelled else { return }
                snapshot = next; problem = nil; loadedKey = requested
            } catch {
                guard !Task.isCancelled else { return }
                snapshot = nil; problem = error.localizedDescription; loadedKey = requested
            }
        }
    }

    private func paint(context: GraphicsContext, size: CGSize, snapshot: FlowLayerSnapshot,
                       angles: CGSize, time: TimeInterval) {
        let yaw = -1.14 + angles.width * 0.007
        let pitch = max(-1.35, min(1.35, 0.37 + angles.height * 0.006))
        let (ca, sa, cb, sb) = (cos(yaw), sin(yaw), cos(pitch), sin(pitch))
        let scale = min(size.width * 0.46, size.height * 0.47) / projection.radius
        func project(_ data: [Double], _ i: Int) -> (CGPoint, Double) {
            let x = data[i] - projection.center.x, y = data[i+1] - projection.center.y
            let z = data[i+2] - projection.center.z
            let u = ca*x-sa*y, v = sa*x+ca*y
            let vertical = cb*z-sb*v
            let point = CGPoint(x: size.width/2 + (0.978*u + 0.208*vertical)*scale,
                                y: size.height/2 - (0.978*vertical - 0.208*u)*scale)
            return (point, (cb*v+sb*z)/projection.radius)
        }
        let samples = snapshot.samples
        let count = samples.count/3
        let strideSize = detail ? 1 : 2
        let radius = detail ? 1.1 : 0.76
        var batches = Array(repeating: Path(), count: 6)
        for i in stride(from: 0, to: count, by: strideSize) {
            let (p,depth) = project(samples,3*i)
            let sparkle = i % 53 == 0
            let tone = sparkle ? 2 : depth > 0 ? 1 : 0
            let r = sparkle ? radius*1.9 : radius
            let band = (i*6/count)%2
            batches[band*3+tone].addEllipse(in: CGRect(x: p.x-r, y:p.y-r, width: r*2, height:r*2))
        }
        for j in batches.indices {
            let alpha = [0.4,0.74,0.98][j%3]
            context.fill(batches[j], with: .color(flowColor(snapshot.elements[j/3]).opacity(alpha)))
        }
        guard detail, natal.count >= 3 else { return }
        for (order, link) in snapshot.links.enumerated().reversed() {
            let source = min(count-1, Int((Double(count-1)*link.layerFraction).rounded()))
            let destination = min(natal.count/3-1, Int((Double(natal.count/3-1)*link.natalFraction).rounded()))
            let a = project(samples, 3*source).0, b = project(natal, 3*destination).0
            let color = flowColor(link.element)
            let dx = b.x-a.x, dy = b.y-a.y, length = max(1, hypot(dx,dy))
            let control = CGPoint(x:(a.x+b.x)/2-dy/length*16, y:(a.y+b.y)/2+dx/length*16)
            var line = Path(); line.move(to:a); line.addQuadCurve(to:b, control:control)
            context.stroke(line, with:.color(.black.opacity(0.8)), lineWidth:3)
            context.stroke(line, with:.color(color.opacity(order == 0 ? 0.95 : 0.75)),
                           style: StrokeStyle(lineWidth:1.3, dash:order == 0 ? [] : [3,3]))
            var diamond = Path()
            diamond.move(to:CGPoint(x:a.x, y:a.y-4)); diamond.addLine(to:CGPoint(x:a.x+4,y:a.y))
            diamond.addLine(to:CGPoint(x:a.x,y:a.y+4)); diamond.addLine(to:CGPoint(x:a.x-4,y:a.y)); diamond.closeSubpath()
            let target = Path(ellipseIn:CGRect(x:b.x-5,y:b.y-5,width:10,height:10))
            context.fill(diamond, with:.color(.black)); context.stroke(diamond,with:.color(color),lineWidth:1.6)
            context.fill(target, with:.color(.black)); context.stroke(target,with:.color(color),lineWidth:1.6)
            for j in 0..<4 {
                let t = (time*0.19 + Double(j)/4).truncatingRemainder(dividingBy:1), u = 1-t
                let x = u*u*a.x + 2*u*t*control.x + t*t*b.x
                let y = u*u*a.y + 2*u*t*control.y + t*t*b.y
                context.fill(Path(ellipseIn:CGRect(x:x-1.5,y:y-1.5,width:3,height:3)),with:.color(color))
            }
        }
    }
}

private func flowColor(_ element: String) -> Color {
    NatalElement(rawValue: element)?.color ?? .secondary
}
