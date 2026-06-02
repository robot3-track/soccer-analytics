"use client";

type Props = {
  grid: number[][];
  teamLabel: string;
};

export function HeatmapView({ grid, teamLabel }: Props) {
  const max = Math.max(...grid.flat(), 0.001);

  return (
    <div>
      <p className="text-xs text-slate-400 mb-2 uppercase tracking-wide">{teamLabel}</p>
      <div
        className="grid gap-px rounded-lg overflow-hidden border border-panelBorder"
        style={{
          gridTemplateColumns: `repeat(${grid[0]?.length ?? 1}, minmax(0, 1fr))`,
        }}
      >
        {grid.flatMap((row, ri) =>
          row.map((val, ci) => {
            const t = val / max;
            const r = Math.round(34 + t * 200);
            const g = Math.round(80 + t * 120);
            const b = Math.round(40 + (1 - t) * 40);
            return (
              <div
                key={`${ri}-${ci}`}
                className="aspect-square min-h-[4px]"
                style={{ backgroundColor: `rgb(${r},${g},${b})` }}
                title={val.toFixed(2)}
              />
            );
          })
        )}
      </div>
    </div>
  );
}
