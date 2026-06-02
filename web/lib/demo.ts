import type { AnalysisResult } from "./types";

export const DEMO_ANALYSIS: AnalysisResult = {
  video: "demo_match.mp4",
  fps: 30,
  player_count: 4,
  players: {
    "1": {
      player_id: 1,
      team_id: 0,
      max_speed: 32.4,
      avg_speed: 18.2,
      total_distance: 10.8,
      sprint_count: 18,
      passes_attempted: 42,
      passes_completed: 36,
      pass_accuracy: 85.7,
      shots: 3,
      position_label: "RW",
      pitch_x_norm: 0.72,
      pitch_y_norm: 0.35,
      trail: trailPath(0.72, 0.35, 0.02),
    },
    "2": {
      player_id: 2,
      team_id: 0,
      max_speed: 28.1,
      avg_speed: 15.6,
      total_distance: 9.2,
      sprint_count: 12,
      passes_attempted: 68,
      passes_completed: 61,
      pass_accuracy: 89.7,
      shots: 1,
      position_label: "CM",
      pitch_x_norm: 0.55,
      pitch_y_norm: 0.5,
      trail: trailPath(0.55, 0.5, 0.015),
    },
    "3": {
      player_id: 3,
      team_id: 1,
      max_speed: 34.8,
      avg_speed: 19.4,
      total_distance: 11.4,
      sprint_count: 22,
      passes_attempted: 28,
      passes_completed: 19,
      pass_accuracy: 67.9,
      shots: 6,
      position_label: "ST",
      pitch_x_norm: 0.28,
      pitch_y_norm: 0.42,
      trail: trailPath(0.28, 0.42, 0.025),
    },
    "4": {
      player_id: 4,
      team_id: 1,
      max_speed: 29.5,
      avg_speed: 16.8,
      total_distance: 10.1,
      sprint_count: 14,
      passes_attempted: 55,
      passes_completed: 48,
      pass_accuracy: 87.3,
      shots: 0,
      position_label: "CB",
      pitch_x_norm: 0.35,
      pitch_y_norm: 0.62,
      trail: trailPath(0.35, 0.62, 0.012),
    },
  },
  pass_network: [
    { from: 1, to: 2, count: 12 },
    { from: 2, to: 1, count: 8 },
    { from: 3, to: 4, count: 6 },
    { from: 4, to: 3, count: 9 },
  ],
  heatmap_data: {
    "0": generateHeatmap(0.35),
    "1": generateHeatmap(0.65),
  },
  live_positions: [
    { id: 1, team: 0, x: 0.72, y: 0.35, speed: 24 },
    { id: 2, team: 0, x: 0.55, y: 0.5, speed: 12 },
    { id: 3, team: 1, x: 0.28, y: 0.42, speed: 31 },
    { id: 4, team: 1, x: 0.35, y: 0.62, speed: 8 },
  ],
};

function trailPath(cx: number, cy: number, amp: number): [number, number][] {
  const pts: [number, number][] = [];
  for (let i = 0; i < 40; i++) {
    const t = i / 40;
    pts.push([
      cx - amp * 2 + t * amp * 4 + Math.sin(t * 8) * amp,
      cy + Math.cos(t * 6) * amp * 2,
    ]);
  }
  return pts;
}

function generateHeatmap(bias: number): number[][] {
  const rows = 20;
  const cols = 32;
  const grid: number[][] = [];
  for (let r = 0; r < rows; r++) {
    const row: number[] = [];
    for (let c = 0; c < cols; c++) {
      const dist = Math.hypot(c / cols - bias, r / rows - 0.5);
      row.push(Math.max(0, 1 - dist * 1.8));
    }
    grid.push(row);
  }
  return grid;
}
