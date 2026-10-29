#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <mmsystem.h>

#include <memory>
#include <vector>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetupAudioChannel();
  void PlayPcm16(const std::vector<uint8_t>& data, int sample_rate);
  void StopPlayback();
  bool StartMicCapture(int sample_rate, int chunk_bytes);
  void StopMicCapture();
  void OnWaveInData(WAVEHDR* header);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native audio channel (G.711A decoded PCM playback & Intercom microphone capture).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      audio_channel_;

  HWAVEOUT wave_out_ = nullptr;
  int current_play_sample_rate_ = 0;
  static constexpr size_t kNumOutBuffers = 24;
  WAVEHDR out_headers_[kNumOutBuffers]{};
  std::vector<uint8_t> out_buffers_[kNumOutBuffers];
  size_t next_out_buffer_ = 0;

  HWAVEIN wave_in_ = nullptr;
  bool is_recording_mic_ = false;
  static constexpr size_t kNumInBuffers = 8;
  WAVEHDR in_headers_[kNumInBuffers]{};
  std::vector<uint8_t> in_buffers_[kNumInBuffers];
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
