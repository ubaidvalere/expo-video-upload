import { requireNativeModule } from "expo-modules-core";
import { NativeModule } from "expo-modules-core";

import {
  ProgressEventPayload,
  StateChangeEventPayload,
  CompletedEventPayload,
  ErrorEventPayload,
  ConfigureOptions,
  PendingUploadInfo,
} from "./ExpoVideoUpload.types";

type ExpoVideoUploadEvents = {
  onProgress: (event: ProgressEventPayload) => void;
  onStateChange: (event: StateChangeEventPayload) => void;
  onCompleted: (event: CompletedEventPayload) => void;
  onError: (event: ErrorEventPayload) => void;
};

declare class ExpoVideoUploadModule extends NativeModule<ExpoVideoUploadEvents> {
  /**
   * Configure the upload module. Must be called before startUpload.
   * @param options - { baseURL: string } - the base URL for your multipart-upload API.
   */
  configure(options: ConfigureOptions): Promise<void>;
  startUpload(fileUri: string): Promise<void>;
  pauseUpload(): void;
  resumeUpload(): void;
  abortUpload(): void;
  /**
   * Returns info about a pending upload from a previous session, or null if none.
   * Call this on app start to detect interrupted uploads.
   */
  checkPendingUpload(): Promise<PendingUploadInfo>;
  /**
   * Resumes the pending upload that was detected by checkPendingUpload.
   * Events (onProgress, onStateChange, etc.) will fire as normal.
   */
  resumePendingUpload(): Promise<void>;
}

export default requireNativeModule<ExpoVideoUploadModule>("ExpoVideoUpload");
