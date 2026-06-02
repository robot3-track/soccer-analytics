"use client";

import type { LivePlayer } from "@/lib/types";

const TEAM = ["#60a5fa", "#f87171"];

type Props = {
  players: LivePlayer[];
  selectedId?: number | null;
  trail?: [number, number][];
  onSelect?: (id: number) => void;
};

export function PitchCanvas({ players, selectedId, trail = [], onSelect }: Props) {
  return (
    <div className="card overflow-hidden p-1">
      <svg viewBox="0 0 105 68" className="w-full h-auto" role="img" aria-label="Pitch">
        <defs>
          <linearGradient id="grass" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stopColor="#1e5c38" />
            <stop offset="100%" stopColor="#164a2e" />
          </linearGradient>
        </defs>
        <rect width="105" height="68" fill="url(#grass)" />
        {[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10].map((i) => (
          <rect
            key={i}
            x={i * 10.5}
            y={0}
            width={5.25}
            height={68}
            fill={i % 2 === 0 ? "rgba(255,255,255,0.03)" : "transparent"}
          />
        ))}
        <g stroke="rgba(255,255,255,0.55)" strokeWidth="0.3" fill="none">
          <rect x="2" y="2" width="101" height="64" />
          <line x1="52.5" y1="2" x2="52.5" y2="66" />
          <circle cx="52.5" cy="34" r="9.15" />
          <rect x="2" y="17" width="16.5" height="34" />
          <rect x="86.5" y="17" width="16.5" height="34" />
        </g>

        {trail.length > 1 && (
          <polyline
            points={trail.map(([x, y]) => `${x * 105},${y * 68}`).join(" ")}
            fill="none"
            stroke="#fbbf24"
            strokeWidth="0.5"
            strokeOpacity="0.85"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        )}

        {players.map((p) => {
          const x = p.x * 105;
          const y = p.y * 68;
          const color = TEAM[p.team] ?? "#fff";
          const sel = selectedId === p.id;
          return (
            <g
              key={p.id}
              className="cursor-pointer"
              onClick={() => onSelect?.(p.id)}
            >
              <circle
                cx={x}
                cy={y}
                r={sel ? 2.8 : 2.1}
                fill={color}
                stroke={sel ? "#fde047" : "#fff"}
                strokeWidth={sel ? 0.45 : 0.25}
              />
              <text
                x={x}
                y={y - 3.2}
                textAnchor="middle"
                fill="#fff"
                fontSize="2.6"
                fontWeight="600"
              >
                {p.id}
              </text>
            </g>
          );
        })}
      </svg>
    </div>
  );
}
