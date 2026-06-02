"use client";

type Stat = { label: string; value: string };

export function StatsBar({ stats }: { stats: Stat[] }) {
  return (
    <div className="grid grid-cols-2 sm:grid-cols-4 gap-3">
      {stats.map((s) => (
        <div key={s.label} className="card px-4 py-3">
          <p className="text-[11px] uppercase tracking-wider text-zinc-500">{s.label}</p>
          <p className="text-xl font-semibold text-zinc-100 mt-0.5 tabular-nums">{s.value}</p>
        </div>
      ))}
    </div>
  );
}
