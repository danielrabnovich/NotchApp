import SwiftUI
import UIKit

/// A picture to zoom into the way Photos does: UIKit's own scroll-view zooming, so a pinch zooms
/// around the fingers, a zoomed picture pans, and a double tap zooms in on that spot or back out.
///
/// With `picking`, a single tap marks a spot (`spot`, as fractions of the picture's width and
/// height, whatever the zoom). The mark stays the same size on screen while you zoom.
struct ZoomingImage: UIViewRepresentable {
    let image: UIImage
    @Binding var spot: CGPoint?
    var picking = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView(image: image)
        view.delegate = context.coordinator
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        view.addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        single.require(toFail: double)
        view.addGestureRecognizer(single)
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        context.coordinator.parent = self
        if view.imageView.image !== image { view.setImage(image) }
        view.setSpot(spot)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomingImage
        weak var view: ZoomScrollView?

        init(_ parent: ZoomingImage) { self.parent = parent }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { (scrollView as? ZoomScrollView)?.imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? ZoomScrollView)?.zoomChanged()
        }

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            guard parent.picking, let view else { return }
            let size = view.imageView.bounds.size
            let at = tap.location(in: view.imageView)
            guard size.width > 0, size.height > 0,
                  view.imageView.bounds.insetBy(dx: -12, dy: -12).contains(at) else { return }
            parent.spot = CGPoint(x: min(max(at.x / size.width, 0), 1), y: min(max(at.y / size.height, 0), 1))
        }

        @objc func doubleTapped(_ tap: UITapGestureRecognizer) {
            view?.toggleZoom(at: tap.location(in: view?.imageView))
        }
    }
}

/// The scroll view behind `ZoomingImage`: fits the picture when it's all in view, keeps it centred
/// while it's smaller than the screen, and lets it zoom to six times that.
final class ZoomScrollView: UIScrollView {
    let imageView = UIImageView()
    private let marker = SpotMarker()
    private var fitted = false
    private var lastBounds = CGSize.zero

    init(image: UIImage) {
        super.init(frame: .zero)
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        decelerationRate = .fast
        contentInsetAdjustmentBehavior = .never
        bouncesZoom = true
        backgroundColor = .clear
        imageView.isUserInteractionEnabled = true
        addSubview(imageView)
        imageView.addSubview(marker)
        marker.isHidden = true
        isAccessibilityElement = true
        accessibilityIdentifier = "screen"
        accessibilityLabel = "Your Mac's screen"
        accessibilityTraits = .image
        setImage(image)
    }

    /// How far in, as a percentage of the whole picture fitting the screen.
    override var accessibilityValue: String? {
        get {
            let percent = Int((zoomScale / max(minimumZoomScale, 0.0001) * 100).rounded())
            return percent <= 100 ? "Whole screen" : "Zoomed \(percent)%"
        }
        set {}
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setImage(_ image: UIImage) {
        imageView.image = image
        zoomScale = 1
        imageView.frame = CGRect(origin: .zero, size: image.size)
        contentSize = image.size
        fitted = false
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let size = imageView.image?.size, size.width > 0 else { return }
        // A rotation, or the first layout: fit it again, keeping a zoom the person chose.
        if !fitted || bounds.size != lastBounds {
            let fit = min(bounds.width / size.width, bounds.height / size.height)
            let wasAtFit = !fitted || zoomScale <= minimumZoomScale + 0.001
            minimumZoomScale = fit
            maximumZoomScale = max(fit * 6, 2)
            if wasAtFit { zoomScale = fit }
            fitted = true
            lastBounds = bounds.size
        }
        centre()
    }

    func zoomChanged() {
        centre()
        // The mark keeps its size on screen: counter the zoom it's drawn inside.
        marker.transform = CGAffineTransform(scaleX: 1 / zoomScale, y: 1 / zoomScale)
    }

    /// While the picture is smaller than the screen, the leftover is split evenly around it.
    private func centre() {
        let content = imageView.frame.size
        let x = max(0, (bounds.width - content.width) / 2)
        let y = max(0, (bounds.height - content.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
    }

    /// Zoomed in: back out to the whole picture. At the whole picture: in on the spot tapped.
    func toggleZoom(at point: CGPoint?) {
        if zoomScale > minimumZoomScale + 0.001 {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        guard let point else { return }
        let scale = min(maximumZoomScale, minimumZoomScale * 3)
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                        width: size.width, height: size.height), animated: true)
    }

    func setSpot(_ spot: CGPoint?) {
        guard let spot, let size = imageView.image?.size else {
            marker.isHidden = true
            return
        }
        let wasHidden = marker.isHidden
        marker.isHidden = false
        marker.transform = CGAffineTransform(scaleX: 1 / zoomScale, y: 1 / zoomScale)
        marker.center = CGPoint(x: spot.x * size.width, y: spot.y * size.height)
        if wasHidden { marker.pop() }
    }
}

/// The ring that marks where Guide will act.
private final class SpotMarker: UIView {
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
        isUserInteractionEnabled = false
        backgroundColor = UIColor(NP.guide).withAlphaComponent(0.85)
        layer.cornerRadius = 17
        layer.borderWidth = 3
        layer.borderColor = UIColor.white.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 4
        layer.shadowOffset = .zero
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func pop() {
        let base = transform
        transform = base.scaledBy(x: 0.4, y: 0.4)
        UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0.8) {
            self.transform = base
        }
    }
}
