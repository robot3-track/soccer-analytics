import type { AnalysisResult, LivePlayer, PlayerStats } from "./types";

export function liveFromAnalysis(result: AnalysisResult): LivePlayer[] {
  if (result.live_positions?.length) {
    return result.live_positions;
  }
  return Object.values(result.players).map((p) => ({
    id: p.player_id,
    team: p.team_id,
    x: p.pitch_x_norm ?? 0.5,
    y: p.pitch_y_norm ?? 0.5,
    speed: p.max_speed,
  }));
}

export function trailForPlayer(
  players: Record<string, PlayerStats>,
  playerId: number
): [number, number][] {
  const p = players[String(playerId)];
  return p?.trail ?? [];
}
