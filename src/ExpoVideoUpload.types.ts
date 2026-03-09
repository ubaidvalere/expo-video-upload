export type ChangeEventPayload = {
  value: string;
};

export type ProgressEventPayload = {
  progress: number;
};

export type StateChangeEventPayload = {
  state: 'idle' | 'initializing' | 'uploading' | 'paused' | 'completing' | 'done' | 'failed';
};

export type CompletedEventPayload = {
  location: string;
};

export type ErrorEventPayload = {
  message: string;
};
