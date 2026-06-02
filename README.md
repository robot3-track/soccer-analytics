# Soccer Analytics

YOLOv8 + ByteTrack player tracking with pitch mapping, heatmaps, and a Next.js dashboard.

## Quick start (Windows)

**Terminal 1 — API (tracking engine):**

```powershell
.\scripts\start-backend.ps1
```

**Terminal 2 — Web UI:**

```powershell
.\scripts\start-web.ps1
```

Open http://localhost:3000 and upload a soccer match video. The API runs at http://localhost:8000.

## Deploy web to Vercel

1. Import repo on Vercel, set **Root Directory** to `web`.
2. Add `NEXT_PUBLIC_API_URL` pointing to your hosted Python API.
3. Deploy.

The ML backend must run on a GPU/CPU host (Railway, Render, your PC) — not on Vercel.

## Project layout

| Path | Description |
|------|-------------|
| `soccer_analytics/soccer_analytics/backend/` | FastAPI + YOLOv8 analyzer |
| `web/` | Next.js dashboard (Vercel) |
| `scripts/` | Start helpers |

## How tracking works

1. **YOLOv8** detects people and the ball per frame.
2. **ByteTrack** assigns stable player IDs across frames.
3. **Homography** maps pixel positions to pitch coordinates (105m × 68m).
4. Stats: speed, distance, sprints, heatmaps, pass network inference.

Weights: `backend/yolov8m.pt` (included). First run may download deps via `pip install -r requirements.txt`.
