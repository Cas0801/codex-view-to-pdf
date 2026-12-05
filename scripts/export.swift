import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct ExportError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func log(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

struct SeamError: Error {}

struct Frame {
    let image: CGImage
    let rows: [UInt64]
    let centerRows: [UInt64]
    let flat: [Bool]

    init(_ url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = context.data else {
            throw ExportError("无法读取截图：\(url.lastPathComponent)")
        }
        self.image = image
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = data.assumingMemoryBound(to: UInt32.self)
        var rows: [UInt64] = []
        var centerRows: [UInt64] = []
        let sideInset = image.width / 12
        var flat: [Bool] = []
        for y in 0..<image.height {
            let row = bytes + y * image.width
            var hash: UInt64 = 14695981039346656037
            var centerHash = hash
            var uniform = true
            for x in 0..<image.width {
                // Skip the unspecified byte in RGBX.
                let pixel = row[x] & 0x00ff_ffff
                hash = (hash ^ UInt64(pixel)) &* 1099511628211
                if x >= sideInset && x < image.width - sideInset {
                    centerHash = (centerHash ^ UInt64(pixel)) &* 1099511628211
                }
                uniform = uniform && pixel == (row[0] & 0x00ff_ffff)
            }
            rows.append(hash)
            centerRows.append(centerHash)
            flat.append(uniform)
        }
        self.rows = rows
        self.centerRows = centerRows
        self.flat = flat
    }

    func advance(to next: Frame) throws -> Int {
        let height = rows.count
        guard image.width == next.image.width, height == next.rows.count else {
            throw ExportError("截图尺寸变化，无法拼接。")
        }
        if rows == next.rows { return 0 }
        let minimum = max(24, height / 3)
        func matches(_ before: [UInt64], _ after: [UInt64], inset: Int) -> [Int] {
            let lastOffset = height - max(minimum, 2 * inset + 24)
            guard lastOffset > 0 else { return [] }
            return (1...lastOffset).filter { offset in
                let end = height - offset - inset
                let overlap = after[inset..<end]
                return before[(offset + inset)..<(height - inset)].elementsEqual(overlap)
                    && Set(overlap).count >= 8
            }
        }
        for (before, after, inset) in [
            (rows, next.rows, 0),
            (rows, next.rows, height / 4),
            (centerRows, next.centerRows, height / 4),
        ] {
            let candidates = matches(before, after, inset: inset)
            if candidates.isEmpty { continue }
            guard candidates.count == 1 else { throw SeamError() }
            return candidates[0]
        }
        throw SeamError()
    }
}

struct Band {
    let image: CGImage
    let flat: [Bool]
}

struct Transcript {
    var previous: Frame
    var bands: [Band] = []
    var pendingStart = 0

    var frameCount: Int { bands.count + 1 }

    init(_ first: Frame) {
        previous = first
    }

    private func pendingBand(endingAt end: Int) throws -> Band {
        let rect = CGRect(x: 0, y: pendingStart, width: previous.image.width, height: end - pendingStart)
        guard let strip = previous.image.cropping(to: rect) else {
            throw ExportError("无法裁切截图接缝。")
        }
        return Band(image: strip, flat: Array(previous.flat[pendingStart..<end]))
    }

    mutating func append(_ next: Frame) throws -> Bool {
        let offset = try previous.advance(to: next)
        guard offset > 0 else { return false }
        let inset = next.image.height / 4
        bands.append(try pendingBand(endingAt: offset + inset))
        pendingStart = inset
        previous = next
        return true
    }

    func write(_ output: URL) throws -> Int {
        let bands = try self.bands + [pendingBand(endingAt: previous.image.height)]
        let width = previous.image.width
        let scale = 595.0 / CGFloat(width)
        let target = Int(842 / scale)
        let flat = bands.flatMap(\.flat)
        let temporary = output.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let pdf = CGContext(temporary as CFURL, mediaBox: nil, nil) else {
            throw ExportError("无法创建 PDF，请检查输出目录。")
        }

        var pageStart = 0
        var bandIndex = 0
        var bandStart = 0
        var pageCount = 0
        while pageStart < flat.count {
            var end = min(flat.count, pageStart + target)
            if end < flat.count {
                let pad = max(3, width / 150)
                let earliest = max(pageStart + target * 4 / 5, pad)
                let latest = min(end, flat.count - pad)
                if latest >= earliest,
                   let gap = (earliest...latest).reversed().first(where: {
                       flat[($0 - pad)..<($0 + pad)].allSatisfy { $0 }
                   }) {
                    end = gap
                }
            }
            let pageHeight = CGFloat(end - pageStart) * scale
            var box = CGRect(x: 0, y: 0, width: 595, height: pageHeight)
            pdf.beginPDFPage([kCGPDFContextMediaBox as String: NSData(bytes: &box, length: MemoryLayout<CGRect>.size)] as CFDictionary)
            pdf.interpolationQuality = .none
            var cursor = pageStart
            while cursor < end {
                let band = bands[bandIndex]
                let count = min(end - cursor, bandStart + band.image.height - cursor)
                let source = CGRect(x: 0, y: cursor - bandStart, width: width, height: count)
                guard let strip = band.image.cropping(to: source) else { throw ExportError("分页裁切失败。") }
                let destination = CGRect(x: 0, y: CGFloat(end - cursor - count) * scale,
                                         width: 595, height: CGFloat(count) * scale)
                pdf.draw(strip, in: destination)
                cursor += count
                if cursor == bandStart + band.image.height {
                    bandIndex += 1
                    bandStart = cursor
                }
            }
            pdf.endPDFPage()
            pageStart = end
            pageCount += 1
        }
        pdf.closePDF()
        try FileManager.default.moveItem(at: temporary, to: output)
        return pageCount
    }
}

func mouse() throws -> CGPoint {
    guard let point = CGEvent(source: nil)?.location else { throw ExportError("无法读取光标位置。") }
    return point
}

func corner(_ label: String) throws -> CGPoint {
    log("请将光标移到聊天滚动区域的\(label)，无需点击。")
    for count in (1...7).reversed() {
        log("\(count)…")
        Thread.sleep(forTimeInterval: 1)
    }
    return try mouse()
}

func checkPermissions() -> Bool {
    let recording = CGPreflightScreenCaptureAccess()
    let scrolling = CGPreflightPostEventAccess()
    log("屏幕录制：\(recording ? "已允许" : "未允许")")
    log("辅助功能：\(scrolling ? "已允许" : "未允许")")
    if !recording || !scrolling {
        log("请在「系统设置 → 隐私与安全」中为终端启用「录屏与系统录音」及「设备控制和数据访问」（部分版本称「无障碍」）。")
        log("若终端未列出，可使用 + 添加。授权后用 ⌘Q 退出终端并重新打开，再运行 permissions 检查。")
    }
    return recording && scrolling
}

func capture(allowSingle: Bool, output: URL? = nil, region: CGRect? = nil,
             expectedPID: pid_t? = nil, validateWindow: () throws -> Void = {},
             progress: (String) -> Void = log) throws -> Transcript {
    guard checkPermissions() else {
        throw ExportError("自动捕获需要录屏和模拟滚动权限。")
    }
    let rect: CGRect
    if let region {
        rect = region.integral
    } else {
        log("切到 Codex，设好聊天的展开状态。选区只包含滚动内容，避开固定控件和滚动条。")
        let topLeft = try corner("左上角")
        let bottomRight = try corner("右下角")
        rect = CGRect(x: topLeft.x.rounded(), y: topLeft.y.rounded(),
                      width: (bottomRight.x - topLeft.x).rounded(),
                      height: (bottomRight.y - topLeft.y).rounded())
    }
    guard rect.width >= 180, rect.height >= 180,
          CGDisplayBounds(CGMainDisplayID()).contains(rect) else {
        throw ExportError("请在主显示器上选择至少 180 × 180 点的区域。")
    }
    guard let app = NSWorkspace.shared.frontmostApplication,
          expectedPID == nil || expectedPID == app.processIdentifier,
          let bundle = app.bundleIdentifier,
          bundle.localizedCaseInsensitiveContains("codex") || bundle.localizedCaseInsensitiveContains("chatgpt") else {
        throw ExportError("请让 Codex 或 ChatGPT 桌面窗口位于前台。")
    }
    let middle = CGPoint(x: rect.midX, y: rect.midY)
    let parking = CGPoint(x: rect.minX > 8 ? rect.minX - 6 : rect.maxX + 3, y: rect.midY)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    var savedFrames = 0
    var completed = false
    defer {
        if completed || savedFrames == 0 {
            try? FileManager.default.removeItem(at: directory)
        } else {
            log("已保留 \(savedFrames) 张通过接缝验证的截图：\(directory.path)")
        }
    }
    let screenshot = directory.appendingPathComponent("frame.png")

    func checkForeground() throws {
        try validateWindow()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            throw ExportError("捕获期间前台应用发生变化，导出已停止。")
        }
    }

    func snapshot() throws -> Frame {
        try checkForeground()
        try? FileManager.default.removeItem(at: screenshot)
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        let region = [rect.minX, rect.minY, rect.width, rect.height].map { String(Int($0)) }.joined(separator: ",")
        command.arguments = ["-x", "-t", "png", "-R" + region, screenshot.path]
        try command.run()
        command.waitUntilExit()
        guard command.terminationStatus == 0 else { throw ExportError("macOS 截图失败。") }
        try checkForeground()
        return try Frame(screenshot)
    }

    func scroll(_ step: Int32, units: CGScrollEventUnit = .pixel) throws {
        try checkForeground()
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: units,
                                  wheelCount: 1, wheel1: -step, wheel2: 0, wheel3: 0) else {
            throw ExportError("无法构造滚动事件。")
        }
        CGWarpMouseCursorPosition(middle)
        event.location = middle
        event.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.12)
        CGWarpMouseCursorPosition(parking)
        Thread.sleep(forTimeInterval: 0.8)
    }

    func settledFrame() throws -> Frame {
        var latest = try snapshot()
        for _ in 0..<6 {
            Thread.sleep(forTimeInterval: 0.25)
            let next = try snapshot()
            if latest.rows == next.rows { return next }
            latest = next
        }
        throw ExportError("截图区域仍在变化。请等聊天结束并关闭会变化的控件后再试。")
    }

    CGWarpMouseCursorPosition(parking)
    Thread.sleep(forTimeInterval: 1)
    var first = try settledFrame()
    var stableAtTop = 0
    progress("正在定位聊天顶部…")
    for _ in 0..<60 {
        try scroll(-40, units: .line)
        let next = try settledFrame()
        stableAtTop = first.rows == next.rows ? stableAtTop + 1 : 0
        first = next
        if stableAtTop == 2 { break }
    }
    guard stableAtTop == 2 else { throw ExportError("未能确认聊天已到顶部。请先手动滚到顶部后重试。") }
    func saveFrame() throws {
        let name = String(format: "%04d.png", savedFrames + 1)
        try FileManager.default.copyItem(at: screenshot, to: directory.appendingPathComponent(name))
        savedFrames += 1
    }

    try saveFrame()
    var transcript = Transcript(first)
    var unchanged = 0
    do {
        for index in 1...180 {
            let step = Int32(rect.height * 0.24)
            let lineProbe = unchanged > 0
            try scroll(lineProbe ? 3 : step, units: lineProbe ? .line : .pixel)
            var advanced = false
            do {
                advanced = try transcript.append(settledFrame())
            } catch is SeamError {
                let segment = transcript.frameCount + 1
                progress("第 \(segment) 段接缝验证失败，正在缩小滚动步长重试…")
                for fraction: Double in [0.25, 0.20, 0.15] {
                    try scroll(-max(1, Int32(Double(step) * fraction)))
                    do {
                        advanced = try transcript.append(settledFrame())
                        if advanced { break }
                        // We returned to the previous confirmed frame. Try a smaller advance.
                        try scroll(max(1, step / 8))
                        advanced = try transcript.append(settledFrame())
                        if advanced { break }
                    } catch is SeamError {
                        continue
                    }
                }
                guard advanced else {
                    throw ExportError("无法确认第 \(segment - 1) 段与第 \(segment) 段的截图接缝。")
                }
            }
            if advanced {
                try saveFrame()
                unchanged = 0
                progress("已捕获第 \(transcript.frameCount) 段")
            } else {
                unchanged += 1
                if unchanged == 2 {
                    if transcript.frameCount == 1 && !allowSingle {
                        throw ExportError("选区没有滚动变化，未生成 PDF。请确认选区中心位于聊天消息上。若聊天确实只有一屏，请加 --single-screen。")
                    }
                    completed = true
                    return transcript
                }
            }
            if index == 180 { throw ExportError("达到截图段数上限，未生成可能不完整的 PDF。") }
        }
        throw ExportError("捕获未完成。")
    } catch {
        guard let output, transcript.frameCount > 1 else { throw error }
        let name = output.deletingPathExtension().lastPathComponent
        let partial = availableOutput(output.deletingLastPathComponent().appendingPathComponent(name + "-未完成.pdf"))
        let reason = error.localizedDescription
        do {
            _ = try transcript.write(partial)
        } catch {
            throw ExportError("\(reason) 已确认的截图保存在：\n\(directory.path)")
        }
        throw ExportError("\(reason) 已保存未完成的 PDF：\n\(partial.path)")
    }
}

func availableOutput(_ requested: URL) -> URL {
    var output = requested
    var nextNumber = 2
    while FileManager.default.fileExists(atPath: output.path) {
        let name = requested.deletingPathExtension().lastPathComponent
        output = requested.deletingLastPathComponent().appendingPathComponent("\(name)-\(nextNumber).pdf")
        nextNumber += 1
    }
    return output
}

#if !MENU_APP
do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments == ["permissions"] { exit(checkPermissions() ? 0 : 1) }
    guard arguments.count >= 2, ["capture", "stitch"].contains(arguments[0]),
          (arguments[0] == "capture"
            ? arguments.count == 2 || (arguments.count == 3 && arguments[2] == "--single-screen")
            : arguments.count >= 3) else {
        throw ExportError("用法：export.sh permissions 或 export.sh capture 输出.pdf 或 export.sh stitch 输出.pdf 01.png 02.png …")
    }
    let requested = URL(fileURLWithPath: arguments[1]).standardizedFileURL
    guard requested.pathExtension.lowercased() == "pdf" else {
        throw ExportError("请指定 .pdf 输出路径。")
    }
    let output = availableOutput(requested)
    let transcript: Transcript
    if arguments[0] == "capture" {
        transcript = try capture(allowSingle: arguments.count == 3)
    } else {
        let inputs = arguments.dropFirst(2).map { URL(fileURLWithPath: $0) }
        var stitched = try Transcript(Frame(inputs[0]))
        for input in inputs.dropFirst() {
            do {
                _ = try stitched.append(Frame(input))
            } catch is SeamError {
                throw ExportError("无法确认截图接缝：\(input.lastPathComponent) 与上一张有效截图无法唯一对齐。")
            }
        }
        transcript = stitched
    }
    let pages = try transcript.write(output)
    log("已生成 \(pages) 页，来自 \(transcript.frameCount) 个不同画面。")
    print(output.path)
} catch {
    log(error.localizedDescription)
    exit(1)
}

#endif
