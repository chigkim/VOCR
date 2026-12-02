//
//  Utils.swift
//  VOCR
//
//  Created by Chi Kim on 10/2/22.
//  Copyright © 2022 Chi Kim. All rights reserved.
//

import Cocoa
import Vision
import os

let logger = FileLogger.shared
func log<T>(_ object: T, _ level: OSLogType = .info) {
    logger.log("\(String(describing: object))")
}

struct DetectedBarcode: Equatable {
    let payload: String
    let symbology: VNBarcodeSymbology

    var symbologyName: String {
        Self.symbologyNames[symbology.rawValue]
            ?? symbology.rawValue.replacingOccurrences(
                of: "VNBarcodeSymbology", with: "")
    }

    var displayValue: String {
        "\(symbologyName): \(payload)"
    }

    private static let symbologyNames: [String: String] = [
        "VNBarcodeSymbologyAztec": "Aztec",
        "VNBarcodeSymbologyCodabar": "Codabar",
        "VNBarcodeSymbologyCode128": "Code 128",
        "VNBarcodeSymbologyCode39": "Code 39",
        "VNBarcodeSymbologyCode39Checksum": "Code 39 Checksum",
        "VNBarcodeSymbologyCode39FullASCII": "Code 39 Full ASCII",
        "VNBarcodeSymbologyCode39FullASCIIChecksum": "Code 39 Full ASCII Checksum",
        "VNBarcodeSymbologyCode93": "Code 93",
        "VNBarcodeSymbologyCode93i": "Code 93i",
        "VNBarcodeSymbologyDataMatrix": "Data Matrix",
        "VNBarcodeSymbologyEAN13": "EAN-13",
        "VNBarcodeSymbologyEAN8": "EAN-8",
        "VNBarcodeSymbologyGS1DataBar": "GS1 DataBar",
        "VNBarcodeSymbologyGS1DataBarExpanded": "GS1 DataBar Expanded",
        "VNBarcodeSymbologyGS1DataBarLimited": "GS1 DataBar Limited",
        "VNBarcodeSymbologyI2of5": "Interleaved 2 of 5",
        "VNBarcodeSymbologyI2of5Checksum": "Interleaved 2 of 5 Checksum",
        "VNBarcodeSymbologyITF14": "ITF-14",
        "VNBarcodeSymbologyMicroPDF417": "MicroPDF417",
        "VNBarcodeSymbologyMicroQR": "Micro QR code",
        "VNBarcodeSymbologyMSIPlessey": "MSI Plessey",
        "VNBarcodeSymbologyPDF417": "PDF417",
        "VNBarcodeSymbologyQR": "QR code",
        "VNBarcodeSymbologyUPCE": "UPC-E",
    ]
}

func hide() {
    NSApplication.shared.hide(nil)
    // Close only VOCR's own titled windows; AppKit's borderless status bar and menu windows must be left alone.
    NSApplication.shared.windows
        .filter { $0.styleMask.contains(.titled) }
        .forEach { $0.close() }
}

@discardableResult
func showDialog(_ alert: NSAlert, focusing firstResponder: NSResponder? = nil)
    -> NSApplication.ModalResponse
{
    alert.layout()

    let window = alert.window
    window.level = .modalPanel
    window.initialFirstResponder = firstResponder as? NSView

    NSApp.unhide(nil)
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)

    if let view = firstResponder as? NSView, view.window !== window {
        DispatchQueue.main.async { [weak view, weak window] in
            guard let view, let window, view.window === window else { return }
            window.makeFirstResponder(view)
        }
    } else if let firstResponder {
        window.makeFirstResponder(firstResponder)
    }

    let response = alert.runModal()
    hide()
    return response
}

func alert(_ title: String, _ message: String) {
    DispatchQueue.main.async {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        showDialog(alert)
    }
}

enum DialogBuilder {
    /// Builds a scrollable text-input accessory view for use with `NSAlert.accessoryView`.
    /// `extraView` is appended below the text view (e.g., a checkbox); when non-nil, the
    /// accessory grows by `extraViewHeight` to fit it.
    static func textInput(
        initialText: String,
        width: CGFloat = 760,
        height: CGFloat = 320,
        extraView: NSView? = nil,
        extraViewHeight: CGFloat = 28
    ) -> (accessoryView: NSView, textView: NSTextView) {
        let stackView = NSStackView()
        stackView.orientation = .vertical
        stackView.spacing = 8
        stackView.translatesAutoresizingMaskIntoConstraints = false

        let promptSize = NSSize(width: width, height: height)
        let scrollView = NSScrollView(frame: NSRect(origin: .zero, size: promptSize))
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .bezelBorder

        let textView = NSTextView(frame: scrollView.bounds)
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: promptSize.height)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude)
        textView.string = initialText
        textView.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        textView.textContainer?.containerSize = NSSize(
            width: promptSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        stackView.addArrangedSubview(scrollView)
        if let extraView = extraView {
            stackView.addArrangedSubview(extraView)
        }

        let totalHeight = promptSize.height + (extraView == nil ? 0 : extraViewHeight)
        let accessoryView = NSView(
            frame: NSRect(x: 0, y: 0, width: promptSize.width, height: totalHeight))
        accessoryView.addSubview(stackView)
        NSLayoutConstraint.activate([
            accessoryView.widthAnchor.constraint(equalToConstant: promptSize.width),
            accessoryView.heightAnchor.constraint(equalToConstant: totalHeight),
            stackView.leadingAnchor.constraint(equalTo: accessoryView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: accessoryView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: accessoryView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: accessoryView.bottomAnchor),
            scrollView.widthAnchor.constraint(equalToConstant: promptSize.width),
            scrollView.heightAnchor.constraint(equalToConstant: promptSize.height),
        ])
        return (accessoryView, textView)
    }
}

func askPrompt(value: String) -> (prompt: String, followUp: Bool)? {
    let alert = NSAlert()
    alert.messageText = NSLocalizedString(
        "dialog.prompt.title", value: "Prompt", comment: "Title for prompt dialog")
    alert.addButton(
        withTitle: NSLocalizedString(
            "button.ask", value: "Ask", comment: "Button title to submit a prompt"))
    alert.addButton(
        withTitle: NSLocalizedString(
            "button.cancel", value: "Cancel", comment: "Button title to cancel an action"))

    let followUpButton = NSButton(
        checkboxWithTitle: NSLocalizedString(
            "dialog.followup.checkbox", value: "Follow up",
            comment: "Checkbox label for enabling follow-up mode"), target: nil, action: nil)

    let (accessoryView, inputTextView) = DialogBuilder.textInput(
        initialText: value, extraView: followUpButton)
    alert.accessoryView = accessoryView

    let response = showDialog(alert, focusing: inputTextView)
    if response == .alertFirstButtonReturn {
        return (inputTextView.string, followUpButton.state == .on)
    }
    return nil
}

func grabImage() -> CGImage? {
    var rect: CGRect?
    if Navigation.mode == .WINDOW {
        rect = Navigation.getWindow()
    } else if Navigation.mode == .VOCURSOR {
        rect = Navigation.getVOCursor()
    }
    if let rect = rect,
        let screenshot = ScreenCapture.capture(rect: rect)
    {
        return screenshot
    } else if Navigation.mode == .CAMERA {
        return Navigation.cgImage
    } else if Navigation.mode == .WINDOW && Navigation.windowSelectionCancelled {
        return nil
    } else {
        Accessibility.speakWithSynthesizer(
            String(
                format: NSLocalizedString(
                    "error.access.message", value: "Failed to access %@, %@",
                    comment: "Speech message when failing to access application or window"),
                Navigation.appName, Navigation.windowName))
    }
    return nil
}

func ask(image: CGImage? = nil) {
    let cgImage = image ?? grabImage()
    guard let cgImage = cgImage else { return }
    guard let preset = PresetManager.shared.activePreset() else {
        return
    }
    let presetPrompt = preset.prompt
    let system = preset.systemPrompt
    var prompt = ""
    var followUp = false
    if Settings.usePresetPrompt {
        prompt = presetPrompt
    } else {
        if let customPrompt = askPrompt(value: Settings.prompt) {
            prompt = customPrompt.prompt
            followUp = customPrompt.followUp
            Settings.prompt = prompt
        } else {
            return
        }
    }

    OpenAIAPI.describe(image: cgImage, system: system, prompt: prompt, followUp: followUp) {
        description in
        NSSound(contentsOfFile: "/System/Library/Sounds/Pop.aiff", byReference: true)?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            Accessibility.speak(description)
        }
    }
}

func copyToClipboard(_ string: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(string, forType: .string)
}

func saveImage(_ cgImage: CGImage) throws {
    let savePanel = NSSavePanel()
    savePanel.title = NSLocalizedString(
        "dialog.save.title", value: "Save Your File", comment: "Title for save file dialog")
    savePanel.message = NSLocalizedString(
        "dialog.save.message", value: "Choose a destination and save your file.",
        comment: "Message for save file dialog")
    savePanel.allowedContentTypes = [.png]
    savePanel.nameFieldStringValue = Navigation.appName + ".png"
    savePanel.begin { response in
        hide()
        if response == .OK {
            if let selectedURL = savePanel.url {
                let cicontext = CIContext()
                let ciimage = CIImage(cgImage: cgImage)
                let colorSpace = ciimage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
                try? cicontext.writePNGRepresentation(
                    of: ciimage, to: selectedURL, format: .RGBA8, colorSpace: colorSpace)
            }
        }
        let windows = NSApplication.shared.windows
        NSApplication.shared.hide(nil)
        if windows.indices.contains(1) {
            windows[1].close()
        }
    }
}

enum ScreenCapture {
    static func capture(rect: CGRect) -> CGImage? {
        var displayCount: UInt32 = 0
        var result = CGGetActiveDisplayList(0, nil, &displayCount)
        guard result == .success, displayCount > 0 else {
            log("error: \(result), displayCount: \(displayCount)")
            return nil
        }

        let activeDisplays = UnsafeMutablePointer<CGDirectDisplayID>.allocate(
            capacity: Int(displayCount))
        defer { activeDisplays.deallocate() }

        result = CGGetActiveDisplayList(displayCount, activeDisplays, &displayCount)
        guard result == .success, displayCount > 0 else {
            log("error: \(result), displayCount: \(displayCount)")
            return nil
        }

        guard let cgImage = CGDisplayCreateImage(activeDisplays[0], rect: rect) else {
            return nil
        }
        log("Original: \(cgImage.width), \(cgImage.height)")
        Navigation.cgImage = cgImage
        return cgImage
    }

    static func resized(_ cgImage: CGImage, width: Int, height: Int) -> CGImage? {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: cgImage.bitsPerComponent,
            bytesPerRow: 0,
            space: cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: cgImage.bitmapInfo.rawValue)

        context?.interpolationQuality = .high
        context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context?.makeImage()
    }

    static func base64(_ image: CGImage, type: NSBitmapImageRep.FileType) -> String? {
        let bitmapRep = NSBitmapImageRep(cgImage: image)
        return bitmapRep.representation(using: type, properties: [:])?
            .base64EncodedString(options: [])
    }
}

enum VisionOCR {
    static func recognizedText(in cgImage: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = textRecognitionRequest()
        let requestHandler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try requestHandler.perform([request])
        return request.results ?? []
    }

    static func observations(in cgImage: CGImage, detectObjects: Bool) throws -> (
        observations: [Observation], barcodes: [DetectedBarcode]
    ) {
        let textRecognitionRequest = textRecognitionRequest()
        let rectDetectRequest = rectangleDetectionRequest()
        let barcodeRequest = VNDetectBarcodesRequest()
        let requests: [VNRequest] =
            detectObjects
            ? [textRecognitionRequest, rectDetectRequest, barcodeRequest]
            : [textRecognitionRequest, barcodeRequest]

        let requestHandler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try requestHandler.perform(requests)

        var barcodes: [DetectedBarcode] = []
        if let detectedBarcodes = barcodeRequest.results {
            for barcode in detectedBarcodes {
                if let payload = barcode.payloadStringValue {
                    barcodes.append(DetectedBarcode(payload: payload, symbology: barcode.symbology))
                }
            }
        }

        guard let texts = textRecognitionRequest.results else {
            return ([], barcodes)
        }

        var result = texts.map { Observation($0) }
        guard detectObjects, let boxes = rectDetectRequest.results else {
            return (result, barcodes)
        }

        var boxesNoText: [Observation] = []
        var boxesText: [Observation] = []
        for box in boxes {
            var intersectsText = false
            for text in texts {
                if box.boundingBox.intersects(text.boundingBox) {
                    boxesText.append(
                        Observation(
                            box, value: "Text: " + (text.topCandidates(1).first?.string ?? "")))
                    intersectsText = true
                    break
                }
            }
            if !intersectsText {
                let obs = Observation(box, value: "OBJECT")
                boxesNoText.append(obs)
                result.append(obs)
            }
        }

        log("Box Count: \(boxes.count)")
        log("Text Count: \(texts.count)")
        log("boxesNoText Count: \(boxesNoText.count)")
        log("boxesText count: \(boxesText.count)")
        return (result, barcodes)
    }

    private static func textRecognitionRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.minimumTextHeight = 0
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        request.customWords = []
        request.usesCPUOnly = false
        return request
    }

    private static func rectangleDetectionRequest() -> VNDetectRectanglesRequest {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 1000
        request.minimumConfidence = 0.0
        request.minimumAspectRatio = 0.0
        request.minimumSize = 0.0
        return request
    }
}

func classify(cgImage: CGImage) -> String {
    var message = ""
    var categories: [String: VNConfidence] = [:]
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    let request = VNClassifyImageRequest()
    try? handler.perform([request])
    guard let observations = request.results else {
        return message
    }
    categories =
        observations
        .filter { $0.hasMinimumRecall(0.1, forPrecision: 0.9) }
        .reduce(into: [String: VNConfidence]()) { dict, observation in
            dict[observation.identifier] = observation.confidence
        }
    let classes = categories.sorted(by: { ($0.value > $1.value) })
    log("Classes: \(classes)")
    var count = classes.count
    if count > 0 {
        if count > 5 {
            count = 5
        }

        for c in 0..<count {
            message += "\(classes[c].key), "
        }
        Accessibility.speak(message)
    } else {
        Accessibility.speak(
            NSLocalizedString(
                "dialog.classification.unknown", value: "Unknown",
                comment: "Speech message when image classification returns no results"))
    }
    return message
}

func runAppleScript(file: String) -> String? {
    let bundle = Bundle.main
    guard let script = bundle.url(forResource: file, withExtension: "scpt") else {
        log("AppleScript resource not found: \(file).scpt")
        return nil
    }
    log("\(script)")
    var error: NSDictionary?
    if let scriptObject = NSAppleScript(contentsOf: script, error: &error) {
        var outputError: NSDictionary?
        if let output = scriptObject.executeAndReturnError(&outputError).stringValue {
            log("\(output)")
            return output
        } else {
            log("Output Error: \(String(describing: outputError))")
        }
    }
    return nil
}

/// Starts a new instance of VOCR, then quits this one.
/// Without `createsNewApplicationInstance`, macOS only activates the running instance,
/// so VOCR would quit without coming back.
func relaunch(onFailure: (() -> Void)? = nil) {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(
        at: Bundle.main.bundleURL, configuration: configuration
    ) { _, error in
        // Keep running if the new instance didn't start.
        if let error {
            log("Relaunch failed: \(error)")
            DispatchQueue.main.async { onFailure?() }
            return
        }
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }
}
