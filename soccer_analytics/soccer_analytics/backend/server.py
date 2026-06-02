"""
FastAPI server — Soccer Analytics API (YOLOv8 + ByteTrack).

Run from this directory:
  uvicorn server:app --host 0.0.0.0 --port 8000 --reload
"""

import asyncio
import json
import tempfile
from pathlib import Path
from typing import Optional

from fastapi import FastAPI, WebSocket, WebSocketDisconnect, UploadFile, File, Form, HTTPException
from fastapi.middleware.cors import CORSMiddleware

from analyzer import SoccerAnalyzer, MatchAnalysis, YOLO_AVAILABLE

app = FastAPI(title="Soccer Analytics API", version="1.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

PITCH_W = 105.0
PITCH_H = 68.0

_analyzer: Optional[SoccerAnalyzer] = None
analysis_cache: dict = {}


def get_analyzer(model_size: str = "yolov8m") -> SoccerAnalyzer:
    global _analyzer
    if _analyzer is None:
        _analyzer = SoccerAnalyzer(model_size=model_size)
    return _analyzer


class ConnectionManager:
    def __init__(self):
        self.active: list[WebSocket] = []

    async def connect(self, ws: WebSocket):
        await ws.accept()
        self.active.append(ws)

    def disconnect(self, ws: WebSocket):
        if ws in self.active:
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
            self.disconnect(ws)


manager = ConnectionManager()


def _serialize_analysis(result: MatchAnalysis) -> dict:
    live_positions = []
    for pid, pdata in result.players.items():
        x = pdata.get("pitch_x_norm")
        y = pdata.get("pitch_y_norm")
        if x is None or y is None:
            continue
        live_positions.append({
            "id": int(pid) if str(pid).isdigit() else pid,
            "team": pdata.get("team_id", 0),
            "x": x,
            "y": y,
            "speed": pdata.get("max_speed", 0),
        })

    return {
        "video": result.video_path,
        "fps": result.fps,
        "total_frames": result.total_frames,
        "pitch_size_m": [PITCH_W, PITCH_H],
        "players": result.players,
        "pass_network": result.pass_network,
        "events": result.events[:500],
        "heatmap_data": result.heatmap_data,
        "live_positions": live_positions,
        "player_count": len(result.players),
    }


@app.get("/health")
async def health():
    try:
        az = get_analyzer()
        model_loaded = az.model is not None
    except Exception:
        model_loaded = False
    return {
        "status": "ok",
        "yolo_available": YOLO_AVAILABLE,
        "model_loaded": model_loaded,
    }


@app.post("/analyze/upload")
async def analyze_upload(
    file: UploadFile = File(...),
    model_size: str = Form("yolov8m"),
):
    suffix = Path(file.filename or "video.mp4").suffix or ".mp4"
    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as tmp:
        content = await file.read()
        tmp.write(content)
        tmp_path = tmp.name

    key = Path(tmp_path).stem
    asyncio.create_task(_run_analysis(tmp_path, model_size))
    return {"status": "queued", "key": key, "file": tmp_path}


@app.post("/analyze/url")
async def analyze_url(body: dict):
    url = body.get("url")
    model_size = body.get("model_size", "yolov8m")
    if not url:
        raise HTTPException(400, "url required")
    asyncio.create_task(_download_and_analyze(url, model_size))
    return {"status": "queued", "url": url}


@app.get("/results/{video_key}")
async def get_results(video_key: str):
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    return analysis_cache[video_key]


@app.get("/heatmap/{video_key}/{team_id}")
async def get_heatmap(video_key: str, team_id: int):
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    data = analysis_cache[video_key]
    heatmap = data.get("heatmap_data", {}).get(str(team_id), [])
    return {"team_id": team_id, "grid": heatmap}


@app.get("/player/{video_key}/{player_id}/stats")
async def get_player_stats(video_key: str, player_id: int):
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    players = analysis_cache[video_key].get("players", {})
    player = players.get(str(player_id)) or players.get(player_id)
    if not player:
        raise HTTPException(404, "Player not found")
    return player


@app.get("/pass_network/{video_key}")
async def get_pass_network(video_key: str):
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    return {"network": analysis_cache[video_key].get("pass_network", [])}


@app.get("/tactical_report/{video_key}/{player_id}")
async def get_tactical_report(video_key: str, player_id: int):
    if video_key not in analysis_cache:
        raise HTTPException(404, "Not found")
    players = analysis_cache[video_key].get("players", {})
    player = players.get(str(player_id))
    if not player:
        raise HTTPException(404, "Player not found")
    return {"player_id": player_id, "report": _generate_report(player)}


@app.websocket("/ws/stream")
async def websocket_stream(ws: WebSocket):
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


async def _run_analysis(video_path: str, model_size: str):
    await manager.broadcast({"type": "analysis_started", "video": video_path})
    loop = asyncio.get_running_loop()

    def progress_cb(frame, total, pct):
        asyncio.run_coroutine_threadsafe(
            manager.broadcast({
                "type": "progress",
                "frame": frame,
                "total": total,
                "percent": round(pct * 100, 1),
            }),
            loop,
        )

    try:
        az = get_analyzer(model_size)
        result = await loop.run_in_executor(
            None,
            lambda: az.analyze_video(video_path, progress_cb=progress_cb),
        )
        key = Path(video_path).stem
        payload = _serialize_analysis(result)
        analysis_cache[key] = payload
        await manager.broadcast({
            "type": "analysis_complete",
            "key": key,
            "player_count": payload["player_count"],
            "live_positions": payload["live_positions"],
        })
    except Exception as e:
        await manager.broadcast({"type": "error", "message": str(e)})


async def _download_and_analyze(url: str, model_size: str):
    import urllib.request

    await manager.broadcast({"type": "downloading", "url": url})
    try:
        with tempfile.NamedTemporaryFile(delete=False, suffix=".mp4") as tmp:
            urllib.request.urlretrieve(url, tmp.name)
            await _run_analysis(tmp.name, model_size)
    except Exception as e:
        await manager.broadcast({"type": "error", "message": f"Download failed: {e}"})


async def _stream_video(ws: WebSocket, video_path: str):
    try:
        az = get_analyzer()
        for frame_data in az.analyze_video_stream(video_path):
            players_norm = []
            for p in frame_data.players:
                players_norm.append({
                    **p,
                    "x": round(p["pitch_x"] / PITCH_W, 4),
                    "y": round(p["pitch_y"] / PITCH_H, 4),
                })
            msg = {
                "type": "frame",
                "frame": frame_data.frame_number,
                "timestamp": frame_data.timestamp,
                "players": players_norm,
                "ball": frame_data.ball_position,
                "events": frame_data.events,
            }
            await ws.send_text(json.dumps(msg))
            await asyncio.sleep(0.033)
    except Exception as e:
        await ws.send_text(json.dumps({"type": "error", "message": str(e)}))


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
    if len(lines) <= 8:
        lines.append("  Solid off-ball movement — maintain positioning discipline.")
    return "\n".join(lines)


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000, reload=True)
