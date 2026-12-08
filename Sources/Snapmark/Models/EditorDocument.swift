import AppKit
import Observation

@MainActor @Observable final class EditorDocument {
    let image: CGImage
    let displayScale: CGFloat
    var annotations: [Annotation] = []
    var crop: CGRect?
    var selectedID: UUID?
    var tool: AnnotationTool {
        didSet {
            annotationPreferences.tool = tool
            color = annotationPreferences.color(for: tool)
            strokeWidth = annotationPreferences.strokeWidth(for: tool)
        }
    }
    var color: NSColor { didSet { annotationPreferences.setColor(color, for: tool) } }
    var strokeWidth: CGFloat { didSet { annotationPreferences.setStrokeWidth(strokeWidth, for: tool) } }
    var text = ""
    var zoom: CGFloat = 1
    var status = ""
    var revision = 0
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private let clipboard: any ImageClipboard
    private let annotationPreferences: AnnotationPreferences
    private var clipboardCount: Int?
    private(set) var autoCopyPaused = false
    private struct Snapshot { var annotations: [Annotation]; var crop: CGRect? }
    init(image: CGImage, displayScale: CGFloat = 1, clipboard: (any ImageClipboard)? = nil, annotationPreferences: AnnotationPreferences? = nil) {
        let preferences = annotationPreferences ?? AnnotationPreferences()
        self.image = image; self.displayScale = displayScale; self.clipboard = clipboard ?? SystemImageClipboard(); self.annotationPreferences = preferences
        tool = preferences.tool; color = preferences.color; strokeWidth = preferences.strokeWidth
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var imageSize: CGSize { CGSize(width: image.width, height: image.height) }
    var outputSize: CGSize { crop?.size ?? imageSize }
    var selectedAnnotation: Annotation? { annotations.first { $0.id == selectedID } }
    func checkpoint() {
        undoStack.append(Snapshot(annotations: annotations, crop: crop)); redoStack.removeAll()
    }
    func commit() { revision += 1; automaticCopy() }
    func add(_ annotation: Annotation) { checkpoint(); annotations.append(annotation); selectedID = annotation.id; commit() }
    func addMarker(at center: CGPoint) {
        let number = annotations.filter { $0.tool == .marker }.compactMap(\.number).max().map { $0 + 1 } ?? 1
        let radius = CGFloat(AnnotationTool.marker.sizeInPixels(for: strokeWidth)) * displayScale / 2
        add(Annotation(tool: .marker, points: [CGPoint(x: center.x - radius, y: center.y - radius), CGPoint(x: center.x + radius, y: center.y + radius)], color: color, width: strokeWidth, number: number, displayScale: displayScale))
    }
    func setCrop(_ rect: CGRect) {
        let clipped = rect.integral.intersection(CGRect(origin: .zero, size: imageSize))
        guard clipped.width >= 2, clipped.height >= 2 else { return }
        checkpoint(); crop = clipped; commit()
    }
    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(Snapshot(annotations: annotations, crop: crop)); annotations = previous.annotations; crop = previous.crop; selectedID = nil; commit()
    }
    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(Snapshot(annotations: annotations, crop: crop)); annotations = next.annotations; crop = next.crop; selectedID = nil; commit()
    }
    func deleteSelection() {
        guard let selectedID, annotations.contains(where: { $0.id == selectedID }) else { return }
        checkpoint(); annotations.removeAll { $0.id == selectedID }; self.selectedID = nil; commit()
    }
    func updateSelectedText() {
        guard let index = annotations.firstIndex(where: { $0.id == selectedID && $0.tool == .text }) else { return }
        checkpoint(); annotations[index].text = text; commit()
    }
    func setSelectedColor(_ color: NSColor) {
        guard let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool.showsColor,
              annotations[index].color != color else { return }
        checkpoint(); annotations[index].color = color; commit()
    }
    func setSelectedSize(_ size: AnnotationSizePreset) {
        guard let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool.sizeTitle != nil else { return }
        var annotation = annotations[index]
        annotation.width = annotation.tool.width(for: size)
        if annotation.tool == .marker {
            let center = CGPoint(x: annotation.rect.midX, y: annotation.rect.midY)
            let radius = CGFloat(annotation.tool.sizeInPixels(for: annotation.width)) * annotation.displayScale / 2
            annotation.points = [CGPoint(x: center.x - radius, y: center.y - radius), CGPoint(x: center.x + radius, y: center.y + radius)]
        }
        guard annotation.width != annotations[index].width || annotation.points != annotations[index].points else { return }
        checkpoint(); annotations[index] = annotation; commit()
    }
    func renderedImage() -> CGImage? { AnnotationRenderer.render(image: image, annotations: annotations, crop: crop) }
    func automaticCopy() {
        guard UserDefaults.standard.object(forKey: "automaticCopy") as? Bool ?? true else { return }
        guard !autoCopyPaused else { return }
        if let clipboardCount, clipboard.changeCount != clipboardCount {
            autoCopyPaused = true; status = "Auto-copy paused: clipboard changed."; return
        }
        copy()
    }
    @discardableResult func copy() -> Bool {
        guard let rendered = renderedImage() else { status = "Could not render screenshot"; return false }
        guard let png = pngData(rendered) else { status = "Could not encode screenshot"; return false }
        clipboard.clear()
        guard clipboard.writePNG(png) else { status = "Could not copy screenshot"; return false }
        clipboardCount = clipboard.changeCount; autoCopyPaused = false; status = "Copied"
        return true
    }
    /// Records the display's resolution so Retina captures paste and open at their on-screen size.
    private func pngData(_ rendered: CGImage) -> Data? {
        let bitmap = NSBitmapImageRep(cgImage: rendered)
        bitmap.size = CGSize(width: CGFloat(rendered.width) / displayScale, height: CGFloat(rendered.height) / displayScale)
        return bitmap.representation(using: .png, properties: [:])
    }
    func exportPNG() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = "Screenshot.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let rendered = renderedImage() else { status = "Could not render screenshot"; return }
        guard let data = pngData(rendered) else { status = "Could not encode screenshot"; return }
        do { try data.write(to: url, options: .atomic); status = "Saved \(url.lastPathComponent)" }
        catch { status = error.localizedDescription }
    }
}
