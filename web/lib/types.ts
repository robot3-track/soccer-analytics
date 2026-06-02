export interface PlayerStats {
  player_id: number;
  team_id: number;
  max_speed: number;
  avg_speed: number;
  total_distance: number;
  sprint_count: number;
  passes_attempted: number;
  passes_completed: number;
  pass_accuracy?: number;
  shots: number;
  position_label: string;
  touches?: number;
  pitch_x?: number;
  pitch_y?: number;
  pitch_x_norm?: number;
  pitch_y_norm?: number;
  trail?: [number, number][];
}

export interface PassEdge {
  from: number;
  to: number;
  count: number;
  from_id?: number;
  to_id?: number;
}

export interface AnalysisResult {
  video: string;
  fps: number;
  total_frames?: number;
  players: Record<string, PlayerStats>;
  pass_network: PassEdge[];
  events?: unknown[];
  heatmap_data?: Record<string, number[][]>;
  live_positions?: LivePlayer[];
  player_count?: number;
}

export type WsMessage =
  | { type: "progress"; frame: number; total: number; percent: number }
  | {
      type: "analysis_complete";
      key: string;
      player_count: number;
      live_positions?: LivePlayer[];
    }
  | { type: "analysis_started"; video: string }
  | { type: "error"; message: string }
  | { type: "frame"; players: LivePlayer[] }
  | { type: "pong" };

export interface LivePlayer {
  id: number;
  team: number;
  x: number;
  y: number;
  speed?: number;
}
