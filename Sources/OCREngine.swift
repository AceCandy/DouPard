import Cocoa
import Vision
import CoreImage

/// 本地文字识别（OCR）—— 系统 Vision 框架，无需额外网络或豆包权限。
/// 对应豆包「全局划词」中把选中区域的文字提出来的本地环节。
enum OCREngine {

    /// 识别图片中的文字，返回识别到的文本行；失败返回空数组
    static func recognize(image: CGImage) async -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        // 覆盖常见语言（中英等），recognitionLanguages 需可用语言
        request.recognitionLanguages = ["zh-Hans", "en-US", "ja-JP", "ko-KR"]

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations = request.results ?? []
        var lines: [String] = []
        for obs in observations {
            if let candidate = obs.topCandidates(1).first {
                lines.append(candidate.string)
            }
        }
        return lines
    }
}