import AVFoundation
import SwiftUI
import UIKit

/// Live preview, letterboxed so it shows exactly the recorded frame. Draws the thirds grid
/// over the video area and handles tap-to-focus.
final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    var showGrid = true { didSet { if oldValue != showGrid { setNeedsLayout() } } }
    var onTap: ((CGPoint) -> Void)?

    private let grid = CAShapeLayer()
    private let frameEdge = CAShapeLayer()
    private let focusBox = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        previewLayer.videoGravity = .resizeAspect
        grid.strokeColor = UIColor.white.withAlphaComponent(0.35).cgColor
        grid.lineWidth = 0.5
        grid.fillColor = nil
        frameEdge.strokeColor = UIColor.white.withAlphaComponent(0.12).cgColor
        frameEdge.lineWidth = 1
        frameEdge.fillColor = nil
        focusBox.strokeColor = UIColor.systemYellow.cgColor
        focusBox.lineWidth = 1.5
        focusBox.fillColor = nil
        focusBox.opacity = 0
        layer.addSublayer(frameEdge)
        layer.addSublayer(grid)
        layer.addSublayer(focusBox)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The part of the view the video actually occupies.
    var videoRect: CGRect {
        let r = previewLayer.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        return r.isEmpty || !r.width.isFinite ? bounds : r.intersection(bounds)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let r = videoRect
        let p = UIBezierPath()
        for i in 1...2 {
            let x = r.minX + r.width * CGFloat(i) / 3
            let y = r.minY + r.height * CGFloat(i) / 3
            p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
            p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        grid.frame = bounds
        grid.path = p.cgPath
        grid.isHidden = !showGrid
        frameEdge.frame = bounds
        frameEdge.path = UIBezierPath(rect: r).cgPath
        frameEdge.isHidden = r.size == bounds.size
        CATransaction.commit()
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let pt = g.location(in: self)
        guard videoRect.contains(pt) else { return }
        onTap?(previewLayer.captureDevicePointConverted(fromLayerPoint: pt))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focusBox.path = UIBezierPath(rect: CGRect(x: pt.x - 36, y: pt.y - 36, width: 72, height: 72)).cgPath
        focusBox.opacity = 1
        CATransaction.commit()
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1; a.toValue = 0; a.beginTime = CACurrentMediaTime() + 0.6; a.duration = 0.4
        a.fillMode = .forwards; a.isRemovedOnCompletion = false
        focusBox.add(a, forKey: "fade")
    }
}

struct CameraPreview: UIViewRepresentable {
    let camera: CameraEngine
    let showGrid: Bool
    let running: Bool

    func makeUIView(context: Context) -> PreviewUIView {
        let v = PreviewUIView()
        camera.attach(v.previewLayer)
        v.onTap = { [weak camera] p in camera?.focus(at: p) }
        v.showGrid = showGrid
        return v
    }

    func updateUIView(_ v: PreviewUIView, context: Context) {
        v.showGrid = showGrid
        if running { camera.applyPreviewRotation() }
        v.setNeedsLayout()
    }
}
