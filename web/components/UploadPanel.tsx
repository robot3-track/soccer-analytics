"use client";

type Props = {
  disabled: boolean;
  progress: number;
  status: string;
  onUpload: (file: File) => void;
  onDemo: () => void;
  demoMode: boolean;
};

export function UploadPanel({
  disabled,
  progress,
  status,
  onUpload,
  onDemo,
  demoMode,
}: Props) {
  return (
    <div className="card p-5 space-y-4">
      <div>
        <h2 className="font-medium text-zinc-200">Video analysis</h2>
        <p className="text-xs text-zinc-500 mt-1 leading-relaxed">{status}</p>
      </div>

      <label
        className={`flex flex-col items-center justify-center gap-2 rounded-xl border border-dashed px-4 py-8 transition-colors ${
          disabled
            ? "border-zinc-800 opacity-50 cursor-not-allowed"
            : "border-zinc-700 hover:border-emerald-600/50 cursor-pointer"
        }`}
      >
        <span className="text-2xl opacity-80">↑</span>
        <span className="text-sm text-zinc-300">Choose match video</span>
        <span className="text-xs text-zinc-600">MP4, MOV, MKV</span>
        <input
          type="file"
          accept="video/*"
          className="hidden"
          disabled={disabled}
          onChange={(e) => {
            const file = e.target.files?.[0];
            if (file) onUpload(file);
            e.target.value = "";
          }}
        />
      </label>

      {progress > 0 && analyzingBar(progress)}

      {(demoMode || !disabled) && (
        <button
          type="button"
          onClick={onDemo}
          disabled={disabled}
          className="btn-ghost w-full"
        >
          {demoMode ? "Preview demo data" : "Load demo"}
        </button>
      )}
    </div>
  );
}

function analyzingBar(progress: number) {
  return (
    <div>
      <div className="h-1.5 rounded-full bg-zinc-800 overflow-hidden">
        <div
          className="h-full bg-emerald-500 transition-all duration-300"
          style={{ width: `${Math.min(100, progress)}%` }}
        />
      </div>
      <p className="text-xs text-zinc-600 mt-1 tabular-nums text-right">
        {progress.toFixed(0)}%
      </p>
    </div>
  );
}
