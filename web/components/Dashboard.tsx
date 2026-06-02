"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  checkBackendHealth,
  fetchResults,
  fetchTacticalReport,
  isDemoMode,
  uploadVideo,
} from "@/lib/api";
import { DEMO_ANALYSIS } from "@/lib/demo";
import { liveFromAnalysis, trailForPlayer } from "@/lib/positions";
import { connectAnalysisSocket } from "@/lib/ws";
import type { AnalysisResult, LivePlayer, WsMessage } from "@/lib/types";
import { HeatmapView } from "./HeatmapView";
import { PitchCanvas } from "./PitchCanvas";
import { PlayerList } from "./PlayerList";
import { StatsBar } from "./StatsBar";
import { UploadPanel } from "./UploadPanel";

function applyResult(
  data: AnalysisResult,
  setResult: (r: AnalysisResult) => void,
  setLive: (p: LivePlayer[]) => void,
  setSelected: (id: number | null) => void
) {
  setResult(data);
  const live = liveFromAnalysis(data);
  setLive(live);
  if (live.length && !data.players[String(live[0].id)]) {
    setSelected(live[0].id);
  } else if (live.length) {
    setSelected(live[0].id);
  }
}

export function Dashboard() {
  const demoMode = isDemoMode();
  const [backendOk, setBackendOk] = useState<boolean | null>(null);
  const [analyzing, setAnalyzing] = useState(false);
  const [progress, setProgress] = useState(0);
  const [status, setStatus] = useState("Upload a match video to begin");
  const [result, setResult] = useState<AnalysisResult | null>(null);
  const [livePlayers, setLivePlayers] = useState<LivePlayer[]>([]);
  const [selectedId, setSelectedId] = useState<number | null>(null);
  const [report, setReport] = useState<string | null>(null);
  const videoKeyRef = useRef<string | null>(null);
  const socketRef = useRef<WebSocket | null>(null);

  useEffect(() => {
    if (demoMode) {
      setBackendOk(null);
      return;
    }
    checkBackendHealth().then(setBackendOk);
  }, [demoMode]);

  const closeSocket = useCallback(() => {
    socketRef.current?.close();
    socketRef.current = null;
  }, []);

  useEffect(() => () => closeSocket(), [closeSocket]);

  const loadDemo = useCallback(() => {
    applyResult(DEMO_ANALYSIS, setResult, setLivePlayers, setSelectedId);
    setStatus("Demo match loaded");
    setProgress(100);
    setAnalyzing(false);
  }, []);

  const handleWsMessage = useCallback((msg: WsMessage) => {
    if (msg.type === "progress") {
      setProgress(msg.percent);
      setStatus(`Tracking players… ${msg.percent.toFixed(0)}%`);
    }
    if (msg.type === "analysis_complete") {
      videoKeyRef.current = msg.key;
      setProgress(100);
      setStatus("Loading results…");
      if (msg.live_positions?.length) {
        setLivePlayers(msg.live_positions);
      }
      fetchResults(msg.key)
        .then((data) => {
          applyResult(data, setResult, setLivePlayers, setSelectedId);
          setStatus(`Tracked ${data.player_count ?? Object.keys(data.players).length} players`);
          setAnalyzing(false);
        })
        .catch(() => {
          setStatus("Analysis finished — refresh if data is missing");
          setAnalyzing(false);
        });
    }
    if (msg.type === "error") {
      setStatus(msg.message);
      setAnalyzing(false);
    }
    if (msg.type === "frame" && msg.players?.length) {
      setLivePlayers(
        msg.players.map((p) => ({
          id: p.id,
          team: p.team,
          x: p.x ?? (p as LivePlayer & { pitch_x?: number }).pitch_x ?? 0.5,
          y: p.y ?? (p as LivePlayer & { pitch_y?: number }).pitch_y ?? 0.5,
          speed: p.speed,
        }))
      );
    }
  }, []);

  const handleUpload = useCallback(
    async (file: File) => {
      if (demoMode) {
        setStatus("Set NEXT_PUBLIC_API_URL=http://localhost:8000 in web/.env.local");
        return;
      }
      setAnalyzing(true);
      setProgress(3);
      setStatus("Connecting to tracker…");
      setResult(null);
      setReport(null);

      closeSocket();
      socketRef.current = connectAnalysisSocket({ onMessage: handleWsMessage });

      try {
        const queued = await uploadVideo(file);
        videoKeyRef.current = queued.key;
        setStatus(`Analyzing ${file.name}…`);
      } catch (e) {
        setStatus(e instanceof Error ? e.message : "Upload failed");
        setAnalyzing(false);
        closeSocket();
      }
    },
    [demoMode, closeSocket, handleWsMessage]
  );

  useEffect(() => {
    if (!selectedId || !result || demoMode) {
      setReport(null);
      return;
    }
    const key = videoKeyRef.current;
    if (!key) return;
    fetchTacticalReport(key, selectedId)
      .then(setReport)
      .catch(() => setReport(null));
  }, [selectedId, result, demoMode]);

  const selectedPlayer = useMemo(() => {
    if (!result || selectedId == null) return null;
    return result.players[String(selectedId)] ?? null;
  }, [result, selectedId]);

  const trail = useMemo(() => {
    if (!result || selectedId == null) return [];
    return trailForPlayer(result.players, selectedId);
  }, [result, selectedId]);

  const heatmapA = result?.heatmap_data?.["0"];
  const heatmapB = result?.heatmap_data?.["1"];
  const playerCount = result
    ? Object.keys(result.players).length
    : 0;

  const summaryStats = useMemo(() => {
    if (!result) return [];
    const players = Object.values(result.players);
    const maxSpd = Math.max(...players.map((p) => p.max_speed), 0);
    const totalDist = players.reduce((s, p) => s + p.total_distance, 0);
    const passes = result.pass_network?.reduce((s, e) => s + e.count, 0) ?? 0;
    return [
      { label: "Players tracked", value: String(playerCount) },
      { label: "Top speed", value: `${maxSpd.toFixed(1)} km/h` },
      { label: "Total distance", value: `${totalDist.toFixed(1)} km` },
      { label: "Pass links", value: String(passes) },
    ];
  }, [result, playerCount]);

  return (
    <div className="space-y-8">
      <header className="flex flex-col sm:flex-row sm:items-end sm:justify-between gap-4">
        <div>
          <p className="text-emerald-500/90 text-sm font-medium tracking-wide uppercase">
            Computer vision
          </p>
          <h1 className="text-3xl sm:text-4xl font-semibold tracking-tight text-white mt-1">
            Soccer Analytics
          </h1>
          <p className="text-zinc-500 mt-2 text-sm max-w-md">
            YOLOv8 detects players, ByteTrack follows them across frames, and
            homography maps every position onto the pitch.
          </p>
        </div>
        <div className="flex items-center gap-2 text-sm text-zinc-500">
          <span
            className={`h-2 w-2 rounded-full ${
              demoMode
                ? "bg-amber-400"
                : backendOk
                  ? "bg-emerald-500"
                  : backendOk === false
                    ? "bg-red-500"
                    : "bg-zinc-600"
            }`}
          />
          {demoMode
            ? "Demo — start API for live tracking"
            : backendOk
              ? "API online"
              : backendOk === false
                ? "Start backend on :8000"
                : "Checking API…"}
        </div>
      </header>

      {summaryStats.length > 0 && <StatsBar stats={summaryStats} />}

      <div className="grid lg:grid-cols-12 gap-6">
        <section className="lg:col-span-8 space-y-5">
          <div>
            <h2 className="text-sm font-medium text-zinc-400 mb-2">Pitch map</h2>
            <PitchCanvas
              players={livePlayers}
              selectedId={selectedId}
              trail={trail}
              onSelect={setSelectedId}
            />
            <p className="text-xs text-zinc-600 mt-2">
              Positions in meters (105×68). Yellow line = movement trail for selected player.
            </p>
          </div>

          {(heatmapA || heatmapB) && (
            <div className="card p-5 grid sm:grid-cols-2 gap-6">
              {heatmapA && <HeatmapView grid={heatmapA} teamLabel="Team A" />}
              {heatmapB && <HeatmapView grid={heatmapB} teamLabel="Team B" />}
            </div>
          )}

          {result?.pass_network && result.pass_network.length > 0 && (
            <div className="card p-5">
              <h2 className="text-sm font-medium text-zinc-400 mb-3">Pass network</h2>
              <div className="flex flex-wrap gap-2">
                {result.pass_network.map((edge, i) => {
                  const from = edge.from ?? edge.from_id ?? 0;
                  const to = edge.to ?? edge.to_id ?? 0;
                  return (
                    <span
                      key={`${from}-${to}-${i}`}
                      className="text-xs px-3 py-1.5 rounded-full bg-zinc-800 text-zinc-300"
                    >
                      {from} → {to}
                      <span className="text-zinc-500 ml-1">×{edge.count}</span>
                    </span>
                  );
                })}
              </div>
            </div>
          )}
        </section>

        <aside className="lg:col-span-4 space-y-5">
          <UploadPanel
            disabled={analyzing}
            progress={progress}
            status={status}
            onUpload={handleUpload}
            onDemo={loadDemo}
            demoMode={demoMode}
          />

          {result && (
            <div className="card p-4">
              <h2 className="text-sm font-medium text-zinc-400 mb-3">Squad</h2>
              <PlayerList
                players={result.players}
                selectedId={selectedId}
                onSelect={setSelectedId}
              />
            </div>
          )}

          {selectedPlayer && (
            <div className="card p-4 space-y-3">
              <div>
                <h2 className="text-lg font-semibold">
                  #{selectedPlayer.player_id}
                </h2>
                <p className="text-sm text-zinc-500">
                  {selectedPlayer.position_label} · Team{" "}
                  {selectedPlayer.team_id === 0 ? "A" : "B"}
                </p>
              </div>
              <dl className="grid grid-cols-2 gap-3 text-sm">
                <div>
                  <dt className="text-zinc-500 text-xs">Max speed</dt>
                  <dd className="font-medium tabular-nums">
                    {selectedPlayer.max_speed.toFixed(1)} km/h
                  </dd>
                </div>
                <div>
                  <dt className="text-zinc-500 text-xs">Avg speed</dt>
                  <dd className="font-medium tabular-nums">
                    {selectedPlayer.avg_speed.toFixed(1)} km/h
                  </dd>
                </div>
                <div>
                  <dt className="text-zinc-500 text-xs">Distance</dt>
                  <dd className="font-medium tabular-nums">
                    {selectedPlayer.total_distance.toFixed(2)} km
                  </dd>
                </div>
                <div>
                  <dt className="text-zinc-500 text-xs">Sprints</dt>
                  <dd className="font-medium tabular-nums">
                    {selectedPlayer.sprint_count}
                  </dd>
                </div>
              </dl>
              {report && (
                <pre className="text-xs p-3 rounded-xl bg-zinc-950/80 text-zinc-400 whitespace-pre-wrap font-mono leading-relaxed border border-zinc-800">
                  {report}
                </pre>
              )}
            </div>
          )}
        </aside>
      </div>
    </div>
  );
}
