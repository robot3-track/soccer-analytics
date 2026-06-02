"""
FastAPI WebSocket Server — Soccer Analytics API
Exposes analysis results to the Flutter mobile app in real-time.

Run: uvicorn api.server:app --host 0.0.0.0 --port 8000 --reload
"""

import asyncio
import json
import os
import tempfile
from pathlib import Path
from typing import Optional

from fastapi import FastAPI, WebSocket, WebSocketDisconnect, UploadFile, File, Form, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, FileResponse
from pydantic import BaseModel

import sys
sys.path.append(str(Path(__file__).parent.parent))
from backend.analyzer import SoccerAnalyzer, MatchAnalysis

app = FastAPI(title="Soccer Analytics API", version="1.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"]
)

# ─── Global State ─────────────────────────────────────────────────────────────

analyzer = SoccerAnalyzer(model_size='yolov8m')
active_connections: list[WebSocket] = []
current_analysis: Optional[MatchAnalysis] = None
analysis_cache: dict = {}   # video_path → analysis result


# ─── WebSocket Manager ────────────────────────────────────────────────────────

class ConnectionManager:
    def __init__(self):
        self.active: list[WebSocket] = []

    async def connect(self, ws: WebSocket):
        await ws.accept()
        self.active.append(ws)

    def disconnect(self, ws: WebSocket):
        self.active.remove(ws)

    async def broadcast(self, data: dict):
        text = json.dumps(data)
        dead = []
        for ws in self.active:
            try:
                await ws.send_text(text)
            except Exception:
                dead.append(ws)
        for ws in dead:
            self.active.remove(ws)

manager = ConnectionManager()


# ─── REST Endpoints ───────────────────────────────────────────────────────────

@app.get("/health")
async def health():
    return {"status": "ok", "yolo_available": True}


@app.post("/analyze/upload")
async def analyze_upload(
    file: UploadFile = File(...),
    model_size: str = Form("yolov8m")
):
    """Upload a local video file and start analysis."""
    suffix = Path(file.filename).suffix
    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as tmp:
        content = await file.read()
        tmp.write(content)
        tmp_path = tmp.name

    # Run analysis in background
    asyncio.create_task(_run_analysis(tmp_path, model_size))
    return {"status": "queued", "file": tmp_path}


@app.post("/analyze/url")
async def analyze_url(body: dict):
    """Download and analyze a video from a URL."""
    url = body.get("url")
    model_size = body.get("model_size", "yolov8m")
    if not url:
        raise HTTPException(400, "url required")

    # Download video
    asyncio.create_task(_download_and_analyze(url, model_size))
    return {"status": "queued", "url": url}


@app.get("/results/{video_key}")
async def get_results(video_key: str):
    """Return cached analysis results for a video."""
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    return analysis_cache[video_key]


@app.get("/heatmap/{video_key}/{team_id}")
async def get_heatmap(video_key: str, team_id: int):
    """Return heatmap grid for a team."""
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    data = analysis_cache[video_key]
    heatmap = data.get("heatmap_data", {}).get(str(team_id), [])
    return {"team_id": team_id, "grid": heatmap}


@app.get("/player/{video_key}/{player_id}/stats")
async def get_player_stats(video_key: str, player_id: int):
    """Full stats for a single player."""
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    players = analysis_cache[video_key].get("players", {})
    player = players.get(str(player_id)) or players.get(player_id)
    if not player:
        raise HTTPException(404, "Player not found")
    return player


@app.get("/pass_network/{video_key}")
async def get_pass_network(video_key: str):
    """Pass network edges for visualization."""
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    return {"network": analysis_cache[video_key].get("pass_network", [])}


@app.get("/tactical_report/{video_key}/{player_id}")
async def get_tactical_report(video_key: str, player_id: int):
    """Generate a text tactical report for a player."""
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    players = analysis_cache[video_key].get("players", {})
    player = players.get(str(player_id))
    if not player:
        raise HTTPException(404, "Player not found")
    report = _generate_report(player)
    return {"player_id": player_id, "report": report}


# ─── WebSocket: Real-time Streaming ──────────────────────────────────────────

@app.websocket("/ws/stream")
async def websocket_stream(ws: WebSocket):
    """
    WebSocket for real-time frame-by-frame player tracking.
    Client sends: {"action": "start", "video_path": "..."}
    Server streams: {type: "frame", data: {players, ball, events}}
    """
    await manager.connect(ws)
    try:
        while True:
            raw = await ws.receive_text()
            msg = json.loads(raw)
            action = msg.get("action")

            if action == "start":
                video_path = msg.get("video_path", "")
                asyncio.create_task(_stream_video(ws, video_path))

            elif action == "ping":
                await ws.send_text(json.dumps({"type": "pong"}))

    except WebSocketDisconnect:
        manager.disconnect(ws)


@app.websocket("/ws/analysis_progress")
async def analysis_progress(ws: WebSocket):
    """Stream analysis progress to the Flutter app."""
    await ws.accept()
    try:
        while True:
            await asyncio.sleep(0.5)
            # Progress is updated by background tasks via shared state
    except WebSocketDisconnect:
        pass


# ─── Background Tasks ─────────────────────────────────────────────────────────

async def _run_analysis(video_path: str, model_size: str):
    """Background analysis task with progress broadcasting."""
    await manager.broadcast({"type": "analysis_started", "video": video_path})

    def progress_cb(frame, total, pct):
        asyncio.create_task(manager.broadcast({
            "type": "progress",
            "frame": frame,
            "total": total,
            "percent": round(pct * 100, 1)
        }))

    try:
        loop = asyncio.get_event_loop()
        result = await loop.run_in_executor(
            None,
            lambda: analyzer.analyze_video(video_path, progress_cb=progress_cb)
        )
        key = Path(video_path).stem
        analysis_cache[key] = {
            "video": result.video_path,
            "fps": result.fps,
            "players": result.players,
            "pass_network": result.pass_network,
            "events": result.events,
            "heatmap_data": result.heatmap_data,
        }
        await manager.broadcast({
            "type": "analysis_complete",
            "key": key,
            "player_count": len(result.players)
        })
    except Exception as e:
        await manager.broadcast({"type": "error", "message": str(e)})


async def _download_and_analyze(url: str, model_size: str):
    """Download video from URL then analyze."""
    import urllib.request
    await manager.broadcast({"type": "downloading", "url": url})
    try:
        with tempfile.NamedTemporaryFile(delete=False, suffix='.mp4') as tmp:
            urllib.request.urlretrieve(url, tmp.name)
            await _run_analysis(tmp.name, model_size)
    except Exception as e:
        await manager.broadcast({"type": "error", "message": f"Download failed: {e}"})


async def _stream_video(ws: WebSocket, video_path: str):
    """Stream real-time frame data via WebSocket."""
    try:
        for frame_data in analyzer.analyze_video_stream(video_path):
            msg = {
                "type": "frame",
                "frame": frame_data.frame_number,
                "timestamp": frame_data.timestamp,
                "players": frame_data.players,
                "ball": frame_data.ball_position,
                "events": frame_data.events
            }
            await ws.send_text(json.dumps(msg))
            await asyncio.sleep(0.033)  # ~30fps
    except Exception as e:
        await ws.send_text(json.dumps({"type": "error", "message": str(e)}))


# ─── Report Generator ─────────────────────────────────────────────────────────

def _generate_report(player: dict) -> str:
    pos = player.get("position_label", "?")
    team = "Team A" if player.get("team_id", 0) == 0 else "Team B"
    spd = player.get("max_speed", 0)
    dist = player.get("total_distance", 0)
    passes = player.get("passes_attempted", 0)
    acc = player.get("pass_accuracy", 0)
    shots = player.get("shots", 0)
    sprint = player.get("sprint_count", 0)

    lines = [
        f"POSITION: {pos} | {team}",
        "",
        "PHYSICAL:",
        f"  Max speed: {spd} km/h",
        f"  Distance covered: {dist} km",
        f"  Sprint count (>25 km/h): {sprint}",
        "",
        "TECHNICAL:",
        f"  Passes attempted: {passes}",
        f"  Pass accuracy: {acc}%",
        f"  Shots: {shots}",
        f"  xG: {shots * 0.15:.2f}",
        "",
        "ASSESSMENT:",
    ]

    if spd > 30:
        lines.append("  Elite pace — use in transition and wide channels.")
    if acc > 88:
        lines.append("  High passing accuracy — reliable ball recycler.")
    if shots > 5:
        lines.append("  Active in front of goal — work on shot placement.")
    if sprint > 15:
        lines.append("  Excellent work rate — high-intensity runner.")
    if dist > 10:
        lines.append("  High total distance — box-to-box engine.")

    return "\n".join(lines)


# ─── Run ──────────────────────────────────────────────────────────────────────

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000, reload=True)
