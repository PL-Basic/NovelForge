export const benchmark: (modelPath: string, requestJson: string) => Promise<string>;
export const cpuFeatures: () => string;
export const cancel: () => void;
export const currentPhase: () => string;
