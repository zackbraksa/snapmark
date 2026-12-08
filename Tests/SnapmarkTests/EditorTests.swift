import AppKit
import Testing
@testable import Snapmark

@MainActor struct EditorTests {
    func image() -> CGImage {
        let context = CGContext(data: nil, width: 100, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 100, height: 80))
        return context.makeImage()!
    }
    @Test func undoRedoPreservesEditableAnnotationsAndCrop() {
        let board = MemoryClipboard()
        let doc = EditorDocument(image: image(), clipboard: board)
        let arrow = Annotation(tool: .arrow, points: [CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 40)], color: .red, width: 4)
        doc.add(arrow); doc.setCrop(CGRect(x: 5, y: 5, width: 60, height: 50))
        #expect(doc.renderedImage()?.width == 60)
        doc.undo(); #expect(doc.crop == nil); #expect(doc.annotations.first?.id == arrow.id)
        doc.undo(); #expect(doc.annotations.isEmpty)
        doc.redo(); #expect(doc.annotations.first?.id == arrow.id)
        doc.selectedID = arrow.id; doc.deleteSelection(); #expect(doc.annotations.isEmpty)
        doc.undo(); #expect(doc.annotations.count == 1)
    }
    @Test func clipboardPausesAfterExternalChangeAndExplicitCopyResumes() {
        let board = MemoryClipboard()
        let doc = EditorDocument(image: image(), clipboard: board)
        #expect(doc.copy()); #expect(board.png != nil)
        board.externalWrite("Something else")
        doc.automaticCopy(); #expect(board.text == "Something else")
        #expect(doc.autoCopyPaused)
        #expect(doc.copy()); #expect(board.png != nil)
        #expect(!doc.autoCopyPaused)
        doc.automaticCopy(); #expect(doc.status == "Copied")
    }
    @Test func failedCopyReportsFailureSoEditorCanRemainOpen() {
        let board = MemoryClipboard()
        board.allowWrite = false
        let doc = EditorDocument(image: image(), clipboard: board)
        #expect(!doc.copy())
        #expect(doc.status == "Could not copy screenshot")
        board.allowWrite = true
        #expect(doc.copy())
        #expect(doc.status == "Copied")
    }
    @Test func restylingSelectionIsUndoableAndLeavesToolPreferencesAlone() {
        let defaults = UserDefaults(suiteName: "EditorTests.restyle")!
        defaults.removePersistentDomain(forName: "EditorTests.restyle")
        let preferences = AnnotationPreferences(defaults: defaults)
        let doc = EditorDocument(image: image(), clipboard: MemoryClipboard(), annotationPreferences: preferences)
        let red = AnnotationColorPreset.red.color, blue = AnnotationColorPreset.blue.color
        doc.add(Annotation(tool: .arrow, points: [.zero, CGPoint(x: 40, y: 40)], color: red, width: 4))
        doc.tool = .select
        doc.setSelectedColor(blue); doc.setSelectedSize(.big)
        #expect(doc.selectedAnnotation?.color == blue)
        #expect(doc.selectedAnnotation?.width == 8)
        #expect(preferences.color(for: .arrow) == red)
        #expect(preferences.strokeWidth(for: .arrow) == 4)
        doc.undo(); #expect(doc.annotations[0].width == 4); #expect(doc.annotations[0].color == blue)
        doc.undo(); #expect(doc.annotations[0].color == red)
    }
    @Test func resizingSelectedMarkerKeepsItsCenterAndSkipsNoOpEdits() {
        let doc = EditorDocument(image: image(), clipboard: MemoryClipboard())
        let points = [CGPoint(x: 26, y: 16), CGPoint(x: 74, y: 64)]
        doc.add(Annotation(tool: .marker, points: points, color: .red, width: 6, number: 1))
        doc.setSelectedSize(.medium)
        #expect(doc.revision == 1)
        doc.setSelectedSize(.big)
        #expect(doc.selectedAnnotation?.rect == CGRect(x: 18, y: 8, width: 64, height: 64))
        #expect(doc.selectedAnnotation?.sizePreset == .big)
    }
    @Test func retinaCapturesScaleAnnotationSizes() {
        let doc = EditorDocument(image: image(), displayScale: 2, clipboard: MemoryClipboard())
        doc.tool = .marker; doc.strokeWidth = AnnotationTool.marker.width(for: .medium)
        doc.addMarker(at: CGPoint(x: 50, y: 40))
        #expect(doc.selectedAnnotation?.rect.width == 96)
        #expect(doc.selectedAnnotation?.sizePreset == .medium)
        doc.setSelectedSize(.small)
        #expect(doc.selectedAnnotation?.rect.width == 64)
        let text = Annotation(tool: .text, points: [.zero], color: .red, width: 4.8, text: "A", displayScale: 2)
        #expect(text.font.pointSize == 48)
        #expect(Annotation(tool: .arrow, points: [.zero], color: .red, width: 4, displayScale: 2).lineWidth == 8)
    }
    @Test func renderedStrokeThickensWithDisplayScale() {
        func inkedRows(_ displayScale: CGFloat) -> Int {
            let line = Annotation(tool: .pen, points: [CGPoint(x: 10, y: 40), CGPoint(x: 90, y: 40)], color: .black, width: 4, displayScale: displayScale)
            let result = NSBitmapImageRep(cgImage: AnnotationRenderer.render(image: image(), annotations: [line], crop: nil)!)
            return (0..<80).filter { result.colorAt(x: 50, y: $0)!.usingColorSpace(.deviceRGB)!.redComponent < 0.5 }.count
        }
        #expect(inkedRows(1) == 4)
        #expect(inkedRows(2) == 8)
    }
    @Test(arguments: [1.0, 2.0]) func copiedPNGKeepsPixelsAndRecordsDisplaySize(displayScale: Double) {
        let board = MemoryClipboard()
        let doc = EditorDocument(image: image(), displayScale: displayScale, clipboard: board)
        doc.setCrop(CGRect(x: 0, y: 0, width: 60, height: 50))
        let copied = NSBitmapImageRep(data: board.png!)!
        #expect(copied.pixelsWide == 60 && copied.pixelsHigh == 50)
        #expect(abs(copied.size.width - 60 / displayScale) < 0.1)
        #expect(abs(NSImage(data: board.png!)!.size.height - 50 / displayScale) < 0.1)
    }
    @Test func outputSizeFollowsCrop() {
        let doc = EditorDocument(image: image(), clipboard: MemoryClipboard())
        #expect(doc.outputSize == CGSize(width: 100, height: 80))
        doc.setCrop(CGRect(x: 5, y: 5, width: 60, height: 50))
        #expect(doc.outputSize == CGSize(width: 60, height: 50))
        doc.undo(); #expect(doc.outputSize == CGSize(width: 100, height: 80))
    }
    @Test func onlyPermissionErrorsOfferScreenRecordingSettings() {
        #expect(CaptureError.isPermissionProblem(CaptureError.permissionDenied))
        #expect(!CaptureError.isPermissionProblem(CaptureError.displayUnavailable))
        #expect(!CaptureError.isPermissionProblem(CaptureError.imageUnavailable))
    }
    @Test func renderedRedactionUsesTopLeftImageCoordinates() {
        let board = MemoryClipboard()
        let doc = EditorDocument(image: image(), clipboard: board)
        doc.annotations = [Annotation(tool: .redact, points: [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 20)], color: .red, width: 4)]
        let result = NSBitmapImageRep(cgImage: doc.renderedImage()!)
        #expect(result.colorAt(x: 10, y: 10)!.usingColorSpace(.deviceRGB)!.redComponent < 0.1)
        #expect(result.colorAt(x: 10, y: 65)!.usingColorSpace(.deviceRGB)!.redComponent > 0.9)
    }
}

@MainActor private final class MemoryClipboard: ImageClipboard {
    var allowWrite = true
    var changeCount = 0
    var png: Data?
    var text: String?
    func clear() { changeCount += 1; png = nil; text = nil }
    func writePNG(_ data: Data) -> Bool { guard allowWrite else { return false }; changeCount += 1; png = data; return true }
    func externalWrite(_ value: String) { clear(); text = value }
}
