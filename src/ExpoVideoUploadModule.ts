import { requireNativeModule } from "expo-modules-core";
import { NativeModule } from "expo-modules-core";

import {
  ProgressEventPayload,
  StateChangeEventPayload,
  CompletedEventPayload,
  ErrorEventPayload,
} from "./ExpoVideoUpload.types";

type ExpoVideoUploadEvents = {
  onProgress: (event: ProgressEventPayload) => void;
  onStateChange: (event: StateChangeEventPayload) => void;
  onCompleted: (event: CompletedEventPayload) => void;
  onError: (event: ErrorEventPayload) => void;
};

declare class ExpoVideoUploadModule extends NativeModule<ExpoVideoUploadEvents> {
  startUpload(fileUri: string): Promise<void>;
  pauseUpload(): void;
  resumeUpload(): void;
  abortUpload(): void;

  // addListener(eventName: 'onProgress', listener: (event: ProgressEventPayload) => void): void;
  // addListener(eventName: 'onStateChange', listener: (event: StateChangeEventPayload) => void): void;
  // addListener(eventName: 'onCompleted', listener: (event: CompletedEventPayload) => void): void;
  // addListener(eventName: 'onError', listener: (event: ErrorEventPayload) => void): void;
}

export default requireNativeModule<ExpoVideoUploadModule>("ExpoVideoUpload");
