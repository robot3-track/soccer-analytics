import type { WsMessage } from "./types";
import { getApiBaseUrl, httpToWs } from "./api";

export type AnalysisWsCallbacks = {
  onMessage: (msg: WsMessage) => void;
  onOpen?: () => void;
  onClose?: () => void;
  onError?: (err: Event) => void;
};

export function connectAnalysisSocket(callbacks: AnalysisWsCallbacks): WebSocket | null {
  const base = getApiBaseUrl();
  if (!base) return null;

  const wsUrl = `${httpToWs(base)}/ws/stream`;
  const socket = new WebSocket(wsUrl);

  socket.onopen = () => {
    callbacks.onOpen?.();
    socket.send(JSON.stringify({ action: "ping" }));
  };

  socket.onmessage = (event) => {
    try {
      const msg = JSON.parse(event.data as string) as WsMessage;
      callbacks.onMessage(msg);
    } catch {
      /* ignore malformed */
    }
  };

  socket.onclose = () => callbacks.onClose?.();
  socket.onerror = (e) => callbacks.onError?.(e);

  return socket;
}
