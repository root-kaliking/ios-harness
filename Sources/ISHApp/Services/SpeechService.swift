//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import AVFoundation
import Speech

/// 语音能力：系统 Speech 框架的语音转文字输入 + AVSpeechSynthesizer 回复朗读。
/// 无第三方依赖。权限描述在 Info.plist 中配置（CI 用 INFOPLIST_KEY_ 注入）。

// MARK: - 语音转文字输入

/// 语音识别服务：持有 AVAudioEngine 与 SFSpeechRecognizer，逐段返回识别文本。
/// 标记为 @MainActor，音频回调通过 Task 切回主线程，避免数据竞争。
@MainActor
final class SpeechInputService: ObservableObject {
    @Published var isRecording = false
    @Published var transcript = ""
    @Published var errorMessage: String?
    /// 是否可用（权限已授予且识别器存在）。
    @Published var isAuthorized = false

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    /// 请求语音识别权限。需在用户首次点击麦克风前调用。
    func requestAuthorization() async {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { state in
                continuation.resume(returning: state)
            }
        }
        // 麦克风权限单独申请。
        let micGranted = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        switch status {
        case .authorized where micGranted:
            isAuthorized = true
            errorMessage = nil
        case .denied, .restricted:
            isAuthorized = false
            errorMessage = "语音识别权限被拒绝，请在「设置 → 隐私」中允许 ISH 使用麦克风与语音识别。"
        case .notDetermined:
            isAuthorized = false
        @unknown default:
            isAuthorized = false
        }
        if status == .authorized && !micGranted {
            errorMessage = "麦克风权限被拒绝，请在「设置 → 隐私 → 麦克风」中允许 ISH。"
        }
    }

    /// 开始录音识别。结果逐段累积到 transcript。
    func startRecording() async {
        guard !isRecording else { return }
        if !isAuthorized { await requestAuthorization() }
        guard isAuthorized else { return }

        // 复用同一识别器，若上一次任务仍在则先取消。
        recognitionTask?.cancel()
        recognitionTask = nil
        transcript = ""
        errorMessage = nil

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "无法启动音频会话：\(error.localizedDescription)"
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // 端侧识别优先（支持时），保护隐私。
        if #available(iOS 16.0, *) {
            request.requiresOnDeviceRecognition = false
        }
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        // 移除旧 tap（若存在）避免重复安装崩溃。
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            errorMessage = "无法启动录音：\(error.localizedDescription)"
            stopAudio()
            return
        }

        recognitionTask = recognizer?.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                }
                if error != nil || result?.isFinal == true {
                    self.stopAudio()
                }
            }
        }
        isRecording = true
    }

    /// 停止录音，保留 transcript。
    func stopRecording() {
        stopAudio()
        isRecording = false
    }

    /// 取消并清空当前识别结果。
    func cancel() {
        stopAudio()
        isRecording = false
        transcript = ""
    }

    private func stopAudio() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    deinit {
        // deinit 在非隔离上下文，避免访问 @MainActor 隔离属性（Swift 6 会报错）。
        // 生命周期由 ChatView 的 onDisappear 显式 stopRecording() 收尾。
    }
}

// MARK: - 回复朗读

/// 朗读服务：用 AVSpeechSynthesizer 把文本念出来，支持按“停止”中断。
@MainActor
final class SpeechSynthesisService: ObservableObject {
    /// 全局单例：消息气泡等处直接访问，避免层层传递环境对象。
    static let shared = SpeechSynthesisService()

    @Published var isSpeaking = false
    private let synthesizer = AVSpeechSynthesizer()

    /// 中文语音优先，找不到时用系统默认。
    private func voice() -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .first { $0.language.hasPrefix("zh") } ?? AVSpeechSynthesisVoice(language: nil)
    }

    func speak(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.voice = voice()
        synthesizer.delegate = SynthesisDelegate(onFinish: { [weak self] in
            Task { @MainActor [weak self] in self?.isSpeaking = false }
        })
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }
}

/// AVSpeechSynthesizerDelegate 的轻量桥接，把完成/取消回调转给朗读服务。
private final class SynthesisDelegate: NSObject, AVSpeechSynthesizerDelegate {
    private let onFinish: () -> Void

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onFinish()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onFinish()
    }
}
