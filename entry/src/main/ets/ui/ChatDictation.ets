import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';
import { audio } from '@kit.AudioKit';
import { localized } from './models/Localized';

const SPEECH_FRAME_BYTES = 640;

export class ChatDictation {
  private generation = 0;
  private engine?: speechRecognizer.SpeechRecognitionEngine;
  private capture?: audio.AudioCapturer;
  private sessionId = '';
  private timer = -1;
  private finishing = false;
  private ended?: () => void;

  async start(context: common.UIAbilityContext, onText: (text: string) => void,
    onEnd: () => void, onError: (message: string) => void): Promise<void> {
    if (!canIUse('SystemCapability.AI.SpeechRecognizer')) {
      onError(localized($r('app.string.dictation_unsupported')));
      return;
    }
    const generation = ++this.generation;
    this.ended = onEnd;
    this.finishing = false;
    const current = () => generation === this.generation;
    const fail = (message: string): void => {
      if (current()) {
        this.cancel();
        onError(message);
      }
    };
    try {
      const permission = await abilityAccessCtrl.createAtManager()
        .requestPermissionsFromUser(context, ['ohos.permission.MICROPHONE']);
      if (!current()) {
        return;
      }
      if (permission.authResults[0] !== 0) {
        fail(localized($r('app.string.dictation_mic_permission')));
        return;
      }
      const engine = await speechRecognizer.createEngine({ language: 'zh-CN', online: 1 });
      if (!current()) {
        engine.shutdown();
        return;
      }
      this.engine = engine;
      const capture = await audio.createAudioCapturer({
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        capturerInfo: { source: audio.SourceType.SOURCE_TYPE_MIC, capturerFlags: 0 }
      });
      if (!current()) {
        await capture.release();
        return;
      }
      this.capture = capture;
      const sessionId = 'orca_' + Date.now().toString() + '_' + generation.toString();
      this.sessionId = sessionId;
      this.feedAudio(capture, engine, sessionId, current, fail);
      const listener: speechRecognizer.RecognitionListener = {
        onStart: (id: string) => {
          if (id === sessionId && current() && !this.finishing) {
            capture.start().catch(() => fail(localized($r('app.string.dictation_mic_start'))));
          }
        },
        onEvent: () => {},
        onResult: (id: string, result: speechRecognizer.SpeechRecognitionResult) => {
          if (id === sessionId && current() && result.isFinal && result.result.trim()) {
            onText(result.result);
          }
        },
        onComplete: (id: string) => {
          if (id === sessionId && current()) {
            this.release();
          }
        },
        onError: (id: string) => {
          if (id === sessionId) {
            fail(localized($r('app.string.dictation_failed')));
          }
        }
      };
      engine.setListener(listener);
      engine.startListening({
        sessionId, audioInfo: { audioType: 'pcm', sampleRate: 16000, soundChannel: 1, sampleBit: 16 }
      });
      this.timer = setTimeout(() => this.finish(), 58000);
    } catch {
      fail(localized($r('app.string.dictation_start_failed')));
    }
  }

  finish(): void {
    const engine = this.engine;
    if (!engine || !this.sessionId) {
      this.cancel();
      return;
    }
    if (this.finishing) {
      return;
    }
    this.finishing = true;
    clearTimeout(this.timer);
    const capture = this.capture;
    this.capture = undefined;
    if (capture) {
      this.releaseCapture(capture).catch(() => {});
    }
    this.timer = setTimeout(() => this.cancel(), 5000);
    try {
      engine.finish(this.sessionId);
    } catch {
      this.cancel();
    }
  }

  cancel(): void {
    this.release();
  }

  private feedAudio(capture: audio.AudioCapturer, engine: speechRecognizer.SpeechRecognitionEngine,
    sessionId: string, current: () => boolean, fail: (message: string) => void): void {
    const frame = new Uint8Array(SPEECH_FRAME_BYTES);
    let filled = 0;
    capture.on('readData', (data: ArrayBuffer) => {
      if (!current() || this.finishing) {
        return;
      }
      const input = new Uint8Array(data);
      try {
        for (let offset = 0; offset < input.length;) {
          const length = Math.min(input.length - offset, frame.length - filled);
          frame.set(input.subarray(offset, offset + length), filled);
          offset += length;
          filled += length;
          if (filled === frame.length) {
            engine.writeAudio(sessionId, frame);
            filled = 0;
          }
        }
      } catch {
        fail(localized($r('app.string.dictation_read_failed')));
      }
    });
  }

  private release(): void {
    this.generation++;
    clearTimeout(this.timer);
    const capture = this.capture;
    this.capture = undefined;
    if (capture) {
      this.releaseCapture(capture).catch(() => {});
    }
    const engine = this.engine;
    this.engine = undefined;
    this.sessionId = '';
    try {
      engine?.shutdown();
    } catch {
      // The native service may already have released the engine after an error.
    }
    const onEnd = this.ended;
    this.ended = undefined;
    onEnd?.();
  }

  private async releaseCapture(capture: audio.AudioCapturer): Promise<void> {
    try {
      if (capture.state === audio.AudioState.STATE_RUNNING) {
        await capture.stop();
      }
    } finally {
      await capture.release();
    }
  }
}
