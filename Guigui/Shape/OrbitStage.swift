import SwiftUI
import SceneKit

// Geometry, chronological tail and camera motion adapted from TAONIQ-iOS ce4e260.
struct OrbitStage: UIViewRepresentable {
    @Environment(\.guiguiFontRevision) private var fontRevision
    let natal: [Double]
    let flow: [Double]
    let frameID: Int
    let isActive: Bool
    let reduceMotion: Bool
    let layout: OrbitLayout
    var flowOnly = false

    func makeUIView(context: Context) -> DualOrbitView { DualOrbitView() }

    func updateUIView(_ view: DualOrbitView, context: Context) {
        view.updateTitles(revision: fontRevision)
        view.arrange(layout, flowOnly: flowOnly)
        view.update(natal: natal, flow: flow, revision: frameID)
        view.setMotion(active: isActive, reduced: reduceMotion)
    }

    static func dismantleUIView(_ view: DualOrbitView, coordinator: ()) { view.stop() }
}

enum OrbitGeometry {
    // A single shared projection; never normalize each plot separately.
    static let center = SIMD3<Double>(-0.3835333153547009, 0.0814441302050235, 0.981558454197919)
    static let radius: Double = 4.158928674224513

    struct Projection: Equatable {
        let center: SIMD3<Double>
        let radius: Double
        static let reference = Projection(center: OrbitGeometry.center, radius: OrbitGeometry.radius)
    }

    /// Fit the two seed clouds together once, then freeze the scale for the
    /// entire playback session. Later deformation does not change the camera.
    static func sharedProjection(natal: [Double], flow: [Double]) -> Projection {
        let clouds = [natal, flow]
        var lower = SIMD3<Double>(repeating: .infinity)
        var upper = SIMD3<Double>(repeating: -.infinity)
        for cloud in clouds where cloud.count % 3 == 0 {
            for i in stride(from: 0, to: cloud.count, by: 3) {
                for axis in 0..<3 where cloud[i + axis].isFinite {
                    lower[axis] = min(lower[axis], cloud[i + axis])
                    upper[axis] = max(upper[axis], cloud[i + axis])
                }
            }
        }
        guard lower.x.isFinite, upper.z.isFinite else { return .reference }
        let center = (lower + upper) / 2
        var radiusSquared = 0.0
        for cloud in clouds where cloud.count % 3 == 0 {
            for i in stride(from: 0, to: cloud.count, by: 3) {
                let point = SIMD3<Double>(cloud[i], cloud[i + 1], cloud[i + 2]) - center
                let square = point.x * point.x + point.y * point.y + point.z * point.z
                if square.isFinite { radiusSquared = max(radiusSquared, square) }
            }
        }
        // Keep genuinely tiny trajectories small rather than magnifying a
        // fixed point into a misleading large shape.
        return Projection(center: center, radius: max(0.65, sqrt(radiusSquared) * 1.08))
    }

    static func vertices(_ points: [Double], projection: Projection = .reference) -> [SCNVector3] {
        guard points.count % 3 == 0 else { return [] }
        return stride(from: 0, to: points.count, by: 3).map { i in
            SCNVector3(Float((points[i] - projection.center.x) / projection.radius),
                       Float((points[i + 1] - projection.center.y) / projection.radius),
                       Float((points[i + 2] - projection.center.z) / projection.radius))
        }
    }

    static func indices(_ points: [Double]) -> [UInt32] {
        guard points.count % 3 == 0, points.count >= 6 else { return [] }
        var result: [UInt32] = []
        result.reserveCapacity((points.count / 3 - 1) * 2)
        for i in 1 ..< points.count / 3 {
            let offset = (i - 1) * 3
            guard points[offset ..< offset + 6].allSatisfy(\.isFinite) else { continue }
            result.append(UInt32(i - 1)); result.append(UInt32(i))
        }
        return result
    }

    /// Keep a short, chronological tail visible over the full observation window.
    /// These are actual final samples, including the integrated off-grid head.
    static func recentPoints(_ points: [Double], count: Int = 160) -> [Double] {
        guard points.count >= 6, points.count % 3 == 0, count >= 2,
              points.allSatisfy(\.isFinite) else { return [] }
        return Array(points.suffix(min(count, points.count / 3) * 3))
    }

    static func make(_ points: [Double], projection: Projection, opacity: CGFloat) -> SCNGeometry? {
        guard points.count >= 6, points.allSatisfy(\.isFinite) else { return nil }
        let vertices = vertices(points, projection: projection)
        let indices = indices(points)
        guard !vertices.isEmpty, !indices.isEmpty else { return nil }
        let data = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let element = SCNGeometryElement(data: data, primitiveType: .line,
                                        primitiveCount: indices.count / 2,
                                        bytesPerIndex: MemoryLayout<UInt32>.size)
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(white: 1, alpha: opacity)
        material.isDoubleSided = true
        material.readsFromDepthBuffer = true
        material.writesToDepthBuffer = false
        material.blendMode = .alpha
        geometry.materials = [material]
        return geometry
    }
}

enum OrbitLayout: Sendable {
    case horizontal, vertical
}

/// Share a camera and the initial projection across both plots throughout playback.
@MainActor final class OrbitViewState {
    struct Pose: Equatable {
        var azimuth: Float = -Float.pi * 0.4
        var elevation: Float = 0.31
        var distance: Float = 2.8
    }

    private(set) var pose = Pose()
    private(set) var projection = OrbitGeometry.Projection.reference
    private(set) var projectionRevision = 0
    fileprivate var resumeRotationAt: CFTimeInterval = 0
    private var natalKey: [Double] = []

    @discardableResult
    func prepareProjection(natal: [Double], flow: [Double]) -> OrbitGeometry.Projection {
        guard natal.count >= 6, flow.count >= 6,
              natal.count % 3 == 0, flow.count % 3 == 0,
              natal != natalKey, natal.allSatisfy(\.isFinite), flow.allSatisfy(\.isFinite) else { return projection }
        natalKey = natal
        projection = OrbitGeometry.sharedProjection(natal: natal, flow: flow)
        projectionRevision += 1
        return projection
    }

    func setPose(_ proposed: Pose) {
        guard proposed.azimuth.isFinite, proposed.elevation.isFinite, proposed.distance.isFinite else { return }
        pose = Pose(azimuth: proposed.azimuth,
                    elevation: min(1.25, max(-1.25, proposed.elevation)),
                    distance: min(7, max(2, proposed.distance)))
    }

    func resetPose() { setPose(Pose()) }

}

private final class AccessibleOrbitView: SCNView {
    var adjust: ((Float) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let camera = pointOfView?.camera else { return }
        // At the default distance (2.8), the normalized seed sphere (r ≤ 1/1.08)
        // spans less than 39° at any rotation. Reserve 48° on the shorter axis.
        let shortHalfAngle = Double.pi * 24 / 180
        let heightToWidth = Double(bounds.height / bounds.width)
        let verticalFOV = CGFloat(2 * atan(tan(shortHalfAngle) * max(1, heightToWidth)) * 180 / .pi)
        camera.projectionDirection = .vertical
        camera.fieldOfView = verticalFOV
    }

    override func accessibilityIncrement() { adjust?(0.25) }
    override func accessibilityDecrement() { adjust?(-0.25) }
}

final class DualOrbitView: UIView, UIGestureRecognizerDelegate {
    private let viewState = OrbitViewState()
    private let panes = [AccessibleOrbitView(), AccessibleOrbitView()]
    private let stack = UIStackView()
    private var titles: [UILabel] = []
    private var titleRevision: Int?
    private var cameras: [SCNNode] = []
    private var orbits: [SCNNode] = []
    private let recentFlow = SCNNode()
    private let flowHead = SCNNode()
    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval?
    private var lastRevision: Int?
    private var lastProjectionRevision = -1
    private var haveNatal = false
    private var motionActive = false
    private var reduceMotion = false
    private var interacting = false
    private var panOrigin = SIMD2<Float>(0, 0)
    private var pinchOrigin: Float = 2.8

    init() {
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.distribution = .fillEqually
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        for (index, pane) in panes.enumerated() {
            let isFlow = index == 1
            let title = isFlow ? "流盘" : "生辰核"
            let panel = UIView()
            panel.backgroundColor = UIColor(white: isFlow ? 0.058 : 0.085, alpha: 1)
            panel.clipsToBounds = true
            panel.layer.cornerCurve = .continuous
            panel.layer.cornerRadius = 16
            panel.layer.borderWidth = 0.5
            panel.layer.borderColor = UIColor(white: 0.22, alpha: 1).cgColor
            stack.addArrangedSubview(panel)
            let label = UILabel()
            label.text = title
            titles.append(label)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = UIColor(white: 0.88, alpha: 1)
            label.isAccessibilityElement = false
            label.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(label)
            pane.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(pane)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 14),
                label.topAnchor.constraint(equalTo: panel.topAnchor, constant: 9),
                label.trailingAnchor.constraint(lessThanOrEqualTo: panel.trailingAnchor, constant: -12),
                pane.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 1),
                pane.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -1),
                pane.topAnchor.constraint(equalTo: label.bottomAnchor),
                pane.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -4)
            ])
            pane.backgroundColor = panel.backgroundColor
            pane.antialiasingMode = .multisampling4X
            pane.preferredFramesPerSecond = 30
            pane.rendersContinuously = false
            pane.isPlaying = false
            pane.allowsCameraControl = false
            pane.scene = SCNScene()
            let camera = SCNNode(); camera.camera = SCNCamera()
            camera.camera?.projectionDirection = .vertical
            camera.camera?.fieldOfView = 48
            camera.camera?.zNear = 0.1; camera.camera?.zFar = 100
            camera.camera?.wantsHDR = false
            pane.scene?.rootNode.addChildNode(camera); pane.pointOfView = camera
            let orbit = SCNNode(); pane.scene?.rootNode.addChildNode(orbit)
            cameras.append(camera); orbits.append(orbit)
            if isFlow {
                pane.scene?.rootNode.addChildNode(recentFlow)
                let dot = SCNSphere(radius: 0.018)
                dot.segmentCount = 12
                let material = SCNMaterial()
                material.lightingModel = .constant
                material.diffuse.contents = UIColor.white
                material.readsFromDepthBuffer = false
                dot.materials = [material]
                flowHead.geometry = dot
                flowHead.renderingOrder = 10
                flowHead.isHidden = true
                pane.scene?.rootNode.addChildNode(flowHead)
            }
            pane.isAccessibilityElement = true
            pane.accessibilityLabel = title + "三维轨迹"
            pane.accessibilityIdentifier = isFlow ? "shape.flow" : "shape.natal"
            pane.accessibilityHint = "单指拖动旋转，双指缩放，双击恢复视角"
            pane.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "恢复视角") { [weak self] _ in self?.resetCamera(); return true }
            ]
            pane.accessibilityTraits = [.image, .adjustable]
            pane.adjust = { [weak self] in self?.turn($0) }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.maximumNumberOfTouches = 1; pane.addGestureRecognizer(pan)
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
            pinch.delegate = self; pane.addGestureRecognizer(pinch)
            let reset = UITapGestureRecognizer(target: self, action: #selector(resetCamera))
            reset.numberOfTapsRequired = 2
            reset.require(toFail: pan); reset.require(toFail: pinch)
            pane.addGestureRecognizer(reset)
        }
        applyCamera()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func updateTitles(revision: Int) {
        guard titleRevision != revision else { return }
        titleRevision = revision
        for title in titles {
            title.font = GuiguiType.uiFont(15, emphasis: true, relativeTo: .subheadline)
        }
    }

    func arrange(_ layout: OrbitLayout, flowOnly: Bool = false) {
        if stack.arrangedSubviews.first?.isHidden != flowOnly { stack.arrangedSubviews.first?.isHidden = flowOnly }
        let axis: NSLayoutConstraint.Axis = layout == .vertical ? .vertical : .horizontal
        if stack.axis != axis { stack.axis = axis }
    }

    func update(natal: [Double], flow: [Double], revision: Int) {
        guard lastRevision != revision else { return }
        let projection = viewState.prepareProjection(natal: natal, flow: flow)
        let projectionChanged = lastProjectionRevision != viewState.projectionRevision
        lastProjectionRevision = viewState.projectionRevision
        if !haveNatal || projectionChanged {
            haveNatal = !natal.isEmpty
            orbits[0].geometry = OrbitGeometry.make(natal, projection: projection, opacity: 0.72)
        }
        if lastRevision != revision || projectionChanged {
            lastRevision = revision
            orbits[1].geometry = OrbitGeometry.make(flow, projection: projection, opacity: 0.52)
            let recent = OrbitGeometry.recentPoints(flow)
            recentFlow.geometry = OrbitGeometry.make(recent, projection: projection, opacity: 0.99)
            // No decorative animation or interpolation: the marker follows the
            // same computed endpoint as the calendar clock, at every speed.
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0
            if let endpoint = OrbitGeometry.vertices(Array(recent.suffix(3)), projection: projection).last {
                flowHead.position = endpoint
                flowHead.isHidden = false
            } else { flowHead.isHidden = true }
            SCNTransaction.commit()
        }
        for pane in panes { pane.setNeedsDisplay() }
    }

    func setMotion(active: Bool, reduced: Bool) {
        motionActive = active; reduceMotion = reduced
        if active && !reduced && window != nil && !isHidden {
            if displayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
                link.add(to: .main, forMode: .common); displayLink = link
            }
        } else { stop() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setMotion(active: motionActive, reduced: reduceMotion)
    }

    func stop() {
        displayLink?.invalidate(); displayLink = nil; lastTick = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = min(0.1, max(0, link.timestamp - (lastTick ?? link.timestamp)))
        lastTick = link.timestamp
        guard motionActive, !isHidden,
              !interacting, link.timestamp >= viewState.resumeRotationAt else { return }
        var pose = viewState.pose
        pose.azimuth += Float(dt) * Float.pi / 30 // one gentle revolution per minute
        updatePose(pose)
    }

    private func applyCamera() {
        let pose = viewState.pose
        let position = SCNVector3(pose.distance * cos(pose.elevation) * sin(pose.azimuth),
                                  pose.distance * sin(pose.elevation), pose.distance * cos(pose.elevation) * cos(pose.azimuth))
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0
        for camera in cameras { camera.position = position; camera.look(at: SCNVector3Zero) }
        SCNTransaction.commit()
        for pane in panes {
            pane.accessibilityValue = "视角 \(Int(pose.azimuth * 180 / .pi))°，仰角 \(Int(pose.elevation * 180 / .pi))°，缩放 \(String(format: "%.2f", 2.8 / pose.distance))×"
            pane.setNeedsDisplay()
        }
    }

    private func updatePose(_ pose: OrbitViewState.Pose) {
        viewState.setPose(pose)
        applyCamera()
    }

    private func turn(_ amount: Float) {
        viewState.resumeRotationAt = CACurrentMediaTime() + 3
        var pose = viewState.pose; pose.azimuth += amount; updatePose(pose)
    }

    @objc private func resetCamera() {
        viewState.resumeRotationAt = CACurrentMediaTime() + 3
        viewState.resetPose(); applyCamera()
    }

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            interacting = true
            let pose = viewState.pose; panOrigin = SIMD2(pose.azimuth, pose.elevation)
        case .changed:
            let translation = gesture.translation(in: gesture.view)
            var pose = viewState.pose
            pose.azimuth = panOrigin.x - Float(translation.x) * 0.008
            pose.elevation = panOrigin.y + Float(translation.y) * 0.008
            updatePose(pose)
        default:
            interacting = false; viewState.resumeRotationAt = CACurrentMediaTime() + 3
        }
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began { interacting = true; pinchOrigin = viewState.pose.distance }
        if gesture.state == .changed, gesture.scale.isFinite, gesture.scale > 0 {
            var pose = viewState.pose; pose.distance = pinchOrigin / Float(gesture.scale)
            updatePose(pose)
        }
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            interacting = false; viewState.resumeRotationAt = CACurrentMediaTime() + 3
        }
    }
}
