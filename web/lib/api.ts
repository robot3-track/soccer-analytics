import type { AnalysisResult } from "./types";

export function getApiBaseUrl(): string {
  const url = process.env.NEXT_PUBLIC_API_URL?.trim() ?? "";
  return url.replace(/\/$/, "");
}

export function isDemoMode(): boolean {
  return !getApiBaseUrl();
}

export function httpToWs(base: string): string {
  if (base.startsWith("https://")) return base.replace("https://", "wss://");
  if (base.startsWith("http://")) return base.replace("http://", "ws://");
  return base;
}

export async function checkBackendHealth(): Promise<boolean> {
  const base = getApiBaseUrl();
  if (!base) return false;
  try {
    const res = await fetch(`${base}/health`, { cache: "no-store" });
    if (!res.ok) return false;
    const data = await res.json();
    return data?.status === "ok";
  } catch {
    return false;
  }
}

export async function uploadVideo(
  file: File,
  modelSize = "yolov8m"
): Promise<{ status: string; key: string; file?: string }> {
  const base = getApiBaseUrl();
  const form = new FormData();
  form.append("file", file);
  form.append("model_size", modelSize);
  const res = await fetch(`${base}/analyze/upload`, {
    method: "POST",
    body: form,
  });
  if (!res.ok) {
    const text = await res.text();
    throw new Error(text || `Upload failed (${res.status})`);
  }
  return res.json();
}

export async function fetchResults(videoKey: string): Promise<AnalysisResult> {
  const base = getApiBaseUrl();
  const res = await fetch(`${base}/results/${encodeURIComponent(videoKey)}`, {
    cache: "no-store",
  });
  if (!res.ok) throw new Error("Results not ready");
  return res.json();
}

export async function fetchTacticalReport(
  videoKey: string,
  playerId: number
): Promise<string> {
  const base = getApiBaseUrl();
  const res = await fetch(
    `${base}/tactical_report/${encodeURIComponent(videoKey)}/${playerId}`,
    { cache: "no-store" }
  );
  if (!res.ok) throw new Error("Report unavailable");
  const data = await res.json();
  return data.report as string;
}
