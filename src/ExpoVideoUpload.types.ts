export type ChangeEventPayload = {
  value: string;
};

export type ProgressEventPayload = {
  progress: number;
};

export type StateChangeEventPayload = {
  state:
    | "idle"
    | "initializing"
    | "uploading"
    | "paused"
    | "completing"
    | "done"
    | "failed";
};

export type CompletedEventPayload = {
  location: string;
};

export type ErrorEventPayload = {
  message: string;
};

export type ConfigureOptions = {
  /** Base URL for your multipart-upload API (e.g. "https://your-api.example.com") */
  baseURL: string;
};

export type PendingUploadInfo = {
  uploadId: string;
  fileKey: string;
  fileName: string;
  fileSize: number;
  totalChunks: number;
  completedChunks: number;
  progress: number;
} | null;
