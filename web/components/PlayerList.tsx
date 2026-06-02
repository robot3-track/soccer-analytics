"use client";

import type { PlayerStats } from "@/lib/types";

type Props = {
  players: Record<string, PlayerStats>;
  selectedId: number | null;
  onSelect: (id: number) => void;
};

const TEAM_BADGE = ["Team A", "Team B"];

export function PlayerList({ players, selectedId, onSelect }: Props) {
  const list = Object.values(players).sort(
    (a, b) => a.team_id - b.team_id || a.player_id - b.player_id
  );

  return (
    <ul className="space-y-2 max-h-80 overflow-y-auto pr-1">
      {list.map((p) => {
        const active = selectedId === p.player_id;
        return (
          <li key={p.player_id}>
            <button
              type="button"
              onClick={() => onSelect(p.player_id)}
              className={`w-full text-left rounded-xl px-3 py-2.5 border transition-colors ${
                active
                  ? "border-emerald-600/60 bg-emerald-500/10"
                  : "border-zinc-800 bg-zinc-900/30 hover:border-zinc-600"
              }`}
            >
              <div className="flex justify-between items-center">
                <span className="font-semibold text-sm">
                  #{p.player_id} · {p.position_label}
                </span>
                <span
                  className={`text-xs px-2 py-0.5 rounded-full ${
                    p.team_id === 0
                      ? "bg-blue-500/20 text-blue-300"
                      : "bg-red-500/20 text-red-300"
                  }`}
                >
                  {TEAM_BADGE[p.team_id] ?? "?"}
                </span>
              </div>
              <div className="mt-1.5 grid grid-cols-3 gap-1 text-xs text-slate-400">
                <span>{p.max_speed.toFixed(1)} km/h</span>
                <span>{p.total_distance.toFixed(1)} km</span>
                <span>
                  {p.pass_accuracy ?? Math.round((p.passes_completed / Math.max(p.passes_attempted, 1)) * 100)}% pass
                </span>
              </div>
            </button>
          </li>
        );
      })}
    </ul>
  );
}
