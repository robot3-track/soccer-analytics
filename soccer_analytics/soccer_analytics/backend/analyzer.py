"""
Soccer Analytics Engine — YOLOv8 + ByteTrack
Detects players, assigns team colors, tracks movement,
computes heatmaps, pass networks, speed, distance, xG.
"""

import cv2
import numpy as np
import json
import time
from pathlib import Path
from collections import defaultdict, deque
from dataclasses import dataclass, asdict, field
from typing import Optional
import math

try:
    from ultralytics import YOLO
    YOLO_AVAILABLE = True
except ImportError:
    YOLO_AVAILABLE = False
    print("[WARN] ultralytics not installed. Run: pip install ultralytics")

try:
    from sklearn.cluster import KMeans
    SKLEARN_AVAILABLE = True
except ImportError:
    SKLEARN_AVAILABLE = False


# ─── Data Models ──────────────────────────────────────────────────────────────

@dataclass
class PlayerStats:
    player_id: int
    team_id: int                    # 0 or 1
    frame_positions: list           # [(frame, pitch_x, pitch_y), ...]
    speeds: list                    # km/h per frame
    max_speed: float = 0.0
    avg_speed: float = 0.0
    total_distance: float = 0.0     # meters
    sprint_count: int = 0           # >25 km/h
    high_intensity_distance: float = 0.0  # meters above 19.8 km/h
    passes_attempted: int = 0
    passes_completed: int = 0
    shots: int = 0
    touches: int = 0
    position_label: str = "?"
    jersey_color_hsv: list = field(default_factory=list)

    @property
    def pass_accuracy(self):
        if self.passes_attempted == 0:
            return 0.0
        return round(self.passes_completed / self.passes_attempted * 100, 1)

    @property
    def xg(self):
        # Simplified: depends on shots and avg distance from goal
        return round(self.shots * 0.15, 2)


@dataclass
class FrameData:
    frame_number: int
    timestamp: float
    players: list           # [{id, team, x, y, speed, bbox}]
    ball_position: Optional[dict]
    events: list            # [{type, player_id, x, y}]


@dataclass
class MatchAnalysis:
    video_path: str
    fps: float
    total_frames: int
    pitch_width_m: float = 105.0
    pitch_height_m: float = 68.0
    players: dict = field(default_factory=dict)  # id -> PlayerStats
    team_possession: list = field(default_factory=list)  # [0,1,0,...] per frame
    pass_network: list = field(default_factory=list)  # [{from, to, count}]
    events: list = field(default_factory=list)
    heatmap_data: dict = field(default_factory=dict)  # team_id -> 2D array


# ─── Team Color Classifier ────────────────────────────────────────────────────

class TeamClassifier:
    """K-Means color clustering on jersey pixels to separate two teams."""

    def __init__(self, n_clusters=2):
        self.n_clusters = n_clusters
        self.kmeans = None
        self.team_colors = []   # [(H_mean, S_mean, V_mean), ...]
        self.fitted = False

    def extract_jersey_color(self, frame: np.ndarray, bbox) -> Optional[np.ndarray]:
        """Crop player torso and return dominant HSV color."""
        x1, y1, x2, y2 = map(int, bbox)
        # Use top 40% of bounding box = torso region
        torso_y2 = y1 + int((y2 - y1) * 0.5)
        torso_y1 = y1 + int((y2 - y1) * 0.15)
        crop = frame[torso_y1:torso_y2, x1:x2]
        if crop.size == 0:
            return None
        hsv = cv2.cvtColor(crop, cv2.COLOR_BGR2HSV)
        # Mask out green (pitch) and very dark/bright pixels
        mask = cv2.inRange(hsv, (30, 40, 40), (90, 255, 255))
        mask = cv2.bitwise_not(mask)
        pixels = hsv.reshape(-1, 3)
        mask_flat = mask.flatten() > 0
        jersey_pixels = pixels[mask_flat]
        if len(jersey_pixels) < 20:
            return None
        return np.mean(jersey_pixels, axis=0)

    def fit(self, colors: list):
        """Fit K-Means on collected jersey colors."""
        if len(colors) < self.n_clusters * 5 or not SKLEARN_AVAILABLE:
            return False
        X = np.array(colors)
        self.kmeans = KMeans(n_clusters=self.n_clusters, n_init=10, random_state=42)
        self.kmeans.fit(X)
        self.team_colors = self.kmeans.cluster_centers_.tolist()
        self.fitted = True
        return True

    def predict(self, color: np.ndarray) -> int:
        """Return team ID (0 or 1) for a jersey color."""
        if not self.fitted or color is None:
            return 0
        return int(self.kmeans.predict([color])[0])


# ─── Pitch Homography ─────────────────────────────────────────────────────────

class PitchMapper:
    """
    Maps pixel coordinates to real-world pitch coordinates (meters)
    using perspective homography.
    
    For production: use manually clicked 4+ pitch landmarks (corner flags,
    penalty spots) to compute the homography matrix. Here we use an
    approximated linear mapping for demo purposes.
    """

    def __init__(self, frame_w: int, frame_h: int,
                 pitch_w: float = 105.0, pitch_h: float = 68.0):
        self.fw = frame_w
        self.fh = frame_h
        self.pw = pitch_w
        self.ph = pitch_h

        # Define approximate source points (pixel corners of visible pitch)
        # These should be clicked manually for accuracy
        pad_x = frame_w * 0.05
        pad_y = frame_h * 0.08
        src = np.float32([
            [pad_x,       pad_y],
            [frame_w - pad_x, pad_y],
            [frame_w - pad_x, frame_h - pad_y],
            [pad_x,       frame_h - pad_y],
        ])
        dst = np.float32([
            [0, 0], [pitch_w, 0], [pitch_w, pitch_h], [0, pitch_h]
        ])
        self.H, _ = cv2.findHomography(src, dst)

    def pixel_to_pitch(self, px: float, py: float) -> tuple:
        """Convert pixel coords to pitch meters."""
        pt = np.array([[[px, py]]], dtype=np.float32)
        result = cv2.perspectiveTransform(pt, self.H)
        x, y = result[0][0]
        # Clamp to pitch boundaries
        x = float(np.clip(x, 0, self.pw))
        y = float(np.clip(y, 0, self.ph))
        return x, y

    def pitch_to_pixel(self, mx: float, my: float) -> tuple:
        """Convert pitch meters to pixel coords (inverse)."""
        H_inv = np.linalg.inv(self.H)
        pt = np.array([[[mx, my]]], dtype=np.float32)
        result = cv2.perspectiveTransform(pt, H_inv)
        return float(result[0][0][0]), float(result[0][0][1])


# ─── Speed & Distance Calculator ─────────────────────────────────────────────

class MovementTracker:
    """Calculates speed and distance from pitch positions."""

    def __init__(self, fps: float, smoothing: int = 5):
        self.fps = fps
        self.smoothing = smoothing
        self.positions = defaultdict(lambda: deque(maxlen=smoothing + 1))
        self.total_distances = defaultdict(float)
        self.speeds = defaultdict(list)

    def update(self, player_id: int, pitch_x: float, pitch_y: float) -> float:
        """Add new position, return current speed in km/h."""
        self.positions[player_id].append((pitch_x, pitch_y, time.time()))
        positions = list(self.positions[player_id])
        
        if len(positions) < 2:
            return 0.0

        # Use smoothed displacement
        dx = positions[-1][0] - positions[-self.smoothing if len(positions) >= self.smoothing else 0][0]
        dy = positions[-1][1] - positions[-self.smoothing if len(positions) >= self.smoothing else 0][1]
        frames = min(self.smoothing, len(positions) - 1)
        
        dist_m = math.sqrt(dx**2 + dy**2)
        time_s = frames / self.fps
        speed_ms = dist_m / time_s if time_s > 0 else 0
        speed_kmh = speed_ms * 3.6
        
        # Clamp unrealistic speeds
        speed_kmh = min(speed_kmh, 38.0)
        
        # Accumulate distance (per-frame distance)
        frame_dist = math.sqrt(
            (positions[-1][0] - positions[-2][0])**2 +
            (positions[-1][1] - positions[-2][1])**2
        )
        self.total_distances[player_id] += frame_dist
        self.speeds[player_id].append(speed_kmh)
        
        return speed_kmh


# ─── Heatmap Generator ────────────────────────────────────────────────────────

class HeatmapGenerator:
    """Accumulates player positions into a 2D density grid."""

    def __init__(self, grid_w: int = 52, grid_h: int = 34,
                 pitch_w: float = 105.0, pitch_h: float = 68.0):
        self.grid_w = grid_w
        self.grid_h = grid_h
        self.pw = pitch_w
        self.ph = pitch_h
        self.grids = defaultdict(lambda: np.zeros((grid_h, grid_w), dtype=np.float32))

    def add_position(self, team_id: int, pitch_x: float, pitch_y: float):
        gx = int(min(pitch_x / self.pw * self.grid_w, self.grid_w - 1))
        gy = int(min(pitch_y / self.ph * self.grid_h, self.grid_h - 1))
        self.grids[team_id][gy, gx] += 1

    def get_normalized(self, team_id: int) -> list:
        grid = self.grids[team_id]
        if grid.max() == 0:
            return grid.tolist()
        # Gaussian blur for smooth heatmap
        blurred = cv2.GaussianBlur(grid, (7, 7), 0)
        normalized = blurred / blurred.max()
        return normalized.tolist()


# ─── Pass Network Builder ─────────────────────────────────────────────────────

class PassNetworkBuilder:
    """
    Infers passes from ball trajectory and player proximity.
    When ball changes rapid direction toward a player, that's a pass completion.
    """

    def __init__(self, completion_radius: float = 3.0):
        self.completion_radius = completion_radius  # meters
        self.pass_log = []
        self.last_possessor = None
        self.ball_history = deque(maxlen=10)

    def update(self, ball_pos: Optional[dict], players_nearby: list, frame: int):
        """Update pass network inference."""
        if ball_pos is None:
            return None

        bx, by = ball_pos.get('pitch_x', 0), ball_pos.get('pitch_y', 0)
        self.ball_history.append((bx, by, frame))

        # Find closest player to ball
        min_dist = float('inf')
        closest = None
        for p in players_nearby:
            d = math.sqrt((p['pitch_x'] - bx)**2 + (p['pitch_y'] - by)**2)
            if d < min_dist:
                min_dist = d
                closest = p

        if closest is None or min_dist > 3.0:
            return None

        # If possession changed between different team players → pass
        if (self.last_possessor is not None and
                self.last_possessor['id'] != closest['id'] and
                self.last_possessor['team'] == closest['team']):
            pass_event = {
                'from_id': self.last_possessor['id'],
                'to_id': closest['id'],
                'frame': frame,
                'team': closest['team'],
                'completed': True
            }
            self.pass_log.append(pass_event)
            self.last_possessor = closest
            return pass_event

        self.last_possessor = closest
        return None

    def get_network(self) -> list:
        """Return aggregated pass network [{from, to, count, team}]."""
        counts = defaultdict(int)
        team_map = {}
        for p in self.pass_log:
            key = (p['from_id'], p['to_id'])
            counts[key] += 1
            team_map[key] = p['team']
        edges = []
        for (fid, tid), count in sorted(counts.items(), key=lambda x: -x[1]):
            edges.append({
                'from_id': fid,
                'to_id': tid,
                'from': fid,
                'to': tid,
                'count': count,
                'team': team_map.get((fid, tid), 0),
            })
        return edges


# ─── Main Analyzer ────────────────────────────────────────────────────────────

class SoccerAnalyzer:
    """
    Full pipeline: Video → YOLO detection → Tracking → Team classification
    → Pitch mapping → Stats → JSON output
    """

    MODEL_CONFIGS = {
        'yolov8n': 'yolov8n.pt',   # nano — fastest
        'yolov8s': 'yolov8s.pt',   # small
        'yolov8m': 'yolov8m.pt',   # medium — recommended
        'yolov8x': 'yolov8x.pt',   # extra-large — most accurate
        'yolo11n': 'yolo11n.pt',   # YOLOv11 nano
        'yolo11m': 'yolo11m.pt',   # YOLOv11 medium
    }

    def __init__(self, model_size: str = 'yolov8m', device: str = 'auto',
                 confidence: float = 0.45, skip_frames: int = 2):
        self.confidence = confidence
        self.skip_frames = skip_frames  # Process every Nth frame
        self.model = None
        self.device = self._resolve_device(device)
        self.model_name = self.MODEL_CONFIGS.get(model_size, 'yolov8m.pt')

        if YOLO_AVAILABLE:
            self._load_model()

    def _resolve_device(self, device: str) -> str:
        import platform
        if device == 'auto':
            try:
                import torch
                if torch.cuda.is_available():
                    return 'cuda'
                elif platform.system() == 'Darwin':
                    return 'mps'
            except ImportError:
                pass
            return 'cpu'
        return device

    def _load_model(self):
        local = Path(__file__).parent / self.model_name
        weights = str(local) if local.exists() else self.model_name
        print(f"[INFO] Loading {weights} on {self.device}...")
        self.model = YOLO(weights)
        print("[INFO] Model loaded.")

    def analyze_video(self, video_path: str, output_dir: str = "output",
                      progress_cb=None) -> MatchAnalysis:
        """
        Main analysis pipeline. Returns full MatchAnalysis.
        progress_cb: callable(frame, total_frames, current_stats)
        """
        Path(output_dir).mkdir(exist_ok=True, parents=True)
        cap = cv2.VideoCapture(video_path)
        if not cap.isOpened():
            raise ValueError(f"Cannot open video: {video_path}")

        fps = cap.get(cv2.CAP_PROP_FPS) or 25.0
        total_frames = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
        fw = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
        fh = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))

        analysis = MatchAnalysis(
            video_path=video_path,
            fps=fps,
            total_frames=total_frames
        )

        # Initialize components
        mapper = PitchMapper(fw, fh)
        movement = MovementTracker(fps)
        heatmap = HeatmapGenerator()
        pass_net = PassNetworkBuilder()
        team_clf = TeamClassifier()
        
        # First pass: collect jersey colors for team classification
        print("[INFO] Sampling frames for team color calibration...")
        jersey_colors = []
        jersey_sample_frames = min(50, total_frames // 4)
        
        for sample_i in range(jersey_sample_frames):
            frame_idx = int(sample_i * total_frames / jersey_sample_frames)
            cap.set(cv2.CAP_PROP_POS_FRAMES, frame_idx)
            ret, frame = cap.read()
            if not ret:
                continue
            if self.model is None:
                break
            results = self.model(frame, classes=[0], conf=self.confidence,
                                 device=self.device, verbose=False)
            for r in results:
                if r.boxes is None:
                    continue
                for bbox in r.boxes.xyxy.tolist():
                    color = team_clf.extract_jersey_color(frame, bbox)
                    if color is not None:
                        jersey_colors.append(color)

        team_clf.fit(jersey_colors)
        print(f"[INFO] Team colors fitted: {len(jersey_colors)} samples")

        # Player ID → team mapping (once classified)
        player_teams = {}
        player_stats_map = {}

        # Main analysis loop
        cap.set(cv2.CAP_PROP_POS_FRAMES, 0)
        frame_idx = 0

        while True:
            ret, frame = cap.read()
            if not ret:
                break

            if frame_idx % self.skip_frames != 0:
                frame_idx += 1
                continue

            frame_data = self._process_frame(
                frame, frame_idx, fps, mapper, movement, heatmap,
                pass_net, team_clf, player_teams, player_stats_map
            )

            if frame_data and frame_data.players:
                analysis.events.extend(frame_data.events)

            if progress_cb and frame_idx % 30 == 0:
                progress = frame_idx / total_frames
                progress_cb(frame_idx, total_frames, progress)

            frame_idx += 1

        cap.release()

        # Finalize stats
        self._finalize_stats(analysis, player_stats_map, movement,
                              heatmap, pass_net)

        # Save JSON
        self._save_results(analysis, output_dir)
        print(f"[INFO] Analysis complete. Results saved to {output_dir}/")
        return analysis

    def _process_frame(self, frame, frame_idx, fps, mapper, movement,
                       heatmap, pass_net, team_clf, player_teams,
                       player_stats_map) -> Optional[FrameData]:
        """Process a single frame through the full pipeline."""
        timestamp = frame_idx / fps
        players_this_frame = []
        events = []
        ball_pos = None

        if self.model is None:
            # Demo mode: generate synthetic data
            return self._synthetic_frame(frame_idx, timestamp)

        fh, fw = frame.shape[:2]
        min_area = fw * fh * 0.0015  # ignore tiny detections (crowd noise)

        results = self.model.track(
            frame,
            classes=[0, 32],  # person + sports ball (COCO)
            conf=self.confidence,
            device=self.device,
            persist=True,
            tracker="bytetrack.yaml",
            verbose=False,
        )

        for r in results:
            if r.boxes is None:
                continue
            for box in r.boxes:
                cls = int(box.cls[0]) if box.cls is not None else -1
                track_id = int(box.id[0]) if box.id is not None else -1
                bbox = box.xyxy[0].tolist()
                bw = bbox[2] - bbox[0]
                bh = bbox[3] - bbox[1]
                if bw * bh < min_area:
                    continue
                cx = (bbox[0] + bbox[2]) / 2
                cy = bbox[3]  # feet on ground

                pitch_x, pitch_y = mapper.pixel_to_pitch(cx, cy)

                if cls == 32:  # Ball
                    ball_pos = {'pixel_x': cx, 'pixel_y': cy,
                                'pitch_x': pitch_x, 'pitch_y': pitch_y}
                    continue

                if cls == 0 and track_id >= 0:  # Person
                    # Team classification
                    if track_id not in player_teams:
                        color = team_clf.extract_jersey_color(frame, bbox)
                        if color is not None:
                            player_teams[track_id] = team_clf.predict(color)
                        else:
                            player_teams[track_id] = 0
                    
                    team_id = player_teams[track_id]
                    speed = movement.update(track_id, pitch_x, pitch_y)

                    # Initialize stats
                    if track_id not in player_stats_map:
                        player_stats_map[track_id] = PlayerStats(
                            player_id=track_id,
                            team_id=team_id,
                            frame_positions=[],
                            speeds=[]
                        )
                    
                    ps = player_stats_map[track_id]
                    ps.frame_positions.append((frame_idx, pitch_x, pitch_y))
                    ps.speeds.append(speed)
                    if speed > ps.max_speed:
                        ps.max_speed = speed
                    ps.total_distance = movement.total_distances[track_id]
                    if speed >= 25.0:
                        ps.sprint_count += 1
                    if speed >= 19.8:
                        ps.high_intensity_distance += 0.5  # rough increment

                    heatmap.add_position(team_id, pitch_x, pitch_y)

                    players_this_frame.append({
                        'id': track_id,
                        'team': team_id,
                        'pitch_x': pitch_x,
                        'pitch_y': pitch_y,
                        'speed': round(speed, 1),
                        'bbox': bbox
                    })

        # Pass network
        pass_event = pass_net.update(ball_pos, players_this_frame, frame_idx)
        if pass_event:
            events.append({'type': 'pass', **pass_event})

        return FrameData(
            frame_number=frame_idx,
            timestamp=timestamp,
            players=players_this_frame,
            ball_position=ball_pos,
            events=events
        )

    def _synthetic_frame(self, frame_idx: int, timestamp: float) -> FrameData:
        """Generate synthetic demo data when YOLO unavailable."""
        import math as m
        players = []
        for i in range(22):
            t = m.pi * 2 * i / 11 + timestamp * 0.1
            base_x = 20 + (i % 11) * 6
            base_y = 15 + (i // 11) * 38
            px = base_x + m.sin(t) * 3
            py = base_y + m.cos(t * 0.7) * 4
            players.append({
                'id': i, 'team': i // 11,
                'pitch_x': round(px, 2), 'pitch_y': round(py, 2),
                'speed': round(abs(m.sin(t) * 15), 1), 'bbox': [0,0,0,0]
            })
        return FrameData(frame_idx, timestamp, players, None, [])

    def _finalize_stats(self, analysis, player_stats_map, movement,
                        heatmap, pass_net):
        """Compute final aggregate stats after processing all frames."""
        pw, ph = analysis.pitch_width_m, analysis.pitch_height_m

        for pid, ps in player_stats_map.items():
            if len(ps.frame_positions) < 15:
                continue  # skip brief false tracks

            if ps.speeds:
                ps.avg_speed = round(float(np.mean(ps.speeds)), 1)
            ps.max_speed = round(ps.max_speed, 1)
            ps.total_distance = round(movement.total_distances[pid] / 1000, 2)

            positions = ps.frame_positions
            avg_x = float(np.mean([p[1] for p in positions]))
            avg_y = float(np.mean([p[2] for p in positions]))
            ps.position_label = self._infer_position(avg_x, avg_y, ps.team_id)

            player_dict = asdict(ps)
            last_x, last_y = positions[-1][1], positions[-1][2]
            step = max(1, len(positions) // 120)
            player_dict["pitch_x"] = round(last_x, 2)
            player_dict["pitch_y"] = round(last_y, 2)
            player_dict["pitch_x_norm"] = round(last_x / pw, 4)
            player_dict["pitch_y_norm"] = round(last_y / ph, 4)
            player_dict["trail"] = [
                [round(p[1] / pw, 4), round(p[2] / ph, 4)]
                for p in positions[::step]
            ]
            player_dict["pass_accuracy"] = ps.pass_accuracy
            analysis.players[pid] = player_dict

        analysis.pass_network = pass_net.get_network()

        for team_id in [0, 1]:
            analysis.heatmap_data[str(team_id)] = heatmap.get_normalized(team_id)

    def _infer_position(self, avg_x: float, avg_y: float, team_id: int) -> str:
        """Infer tactical position from average pitch location."""
        # Normalize: Team B plays right-to-left
        if team_id == 1:
            avg_x = 105 - avg_x
        
        y_zone = 'L' if avg_y < 23 else ('R' if avg_y > 45 else 'C')
        
        if avg_x < 20:
            return 'GK'
        elif avg_x < 38:
            return f'CB' if y_zone == 'C' else f'{y_zone}B'
        elif avg_x < 55:
            return f'CDM' if y_zone == 'C' else f'{y_zone}M'
        elif avg_x < 72:
            return f'CAM' if y_zone == 'C' else f'{y_zone}M'
        elif avg_x < 88:
            return f'{y_zone}W'
        else:
            return 'ST'

    def _save_results(self, analysis: MatchAnalysis, output_dir: str):
        """Save analysis results to JSON."""
        output = {
            'video': analysis.video_path,
            'fps': analysis.fps,
            'total_frames': analysis.total_frames,
            'pitch_size_m': [analysis.pitch_width_m, analysis.pitch_height_m],
            'players': analysis.players,
            'pass_network': analysis.pass_network,
            'events': analysis.events,
            'heatmap_data': analysis.heatmap_data
        }
        out_path = Path(output_dir) / 'analysis.json'
        with open(out_path, 'w') as f:
            json.dump(output, f, indent=2)
        print(f"[INFO] Saved: {out_path}")

    def analyze_video_stream(self, video_path: str):
        """Generator version — yields FrameData objects for real-time streaming."""
        cap = cv2.VideoCapture(video_path)
        fps = cap.get(cv2.CAP_PROP_FPS) or 25.0
        fw = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
        fh = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
        
        mapper = PitchMapper(fw, fh)
        movement = MovementTracker(fps)
        heatmap = HeatmapGenerator()
        pass_net = PassNetworkBuilder()
        team_clf = TeamClassifier()
        player_teams = {}
        player_stats_map = {}
        
        frame_idx = 0
        while True:
            ret, frame = cap.read()
            if not ret:
                break
            if frame_idx % self.skip_frames == 0:
                fd = self._process_frame(
                    frame, frame_idx, fps, mapper, movement, heatmap,
                    pass_net, team_clf, player_teams, player_stats_map
                )
                if fd:
                    yield fd
            frame_idx += 1
        
        cap.release()


# ─── CLI Entry Point ──────────────────────────────────────────────────────────

if __name__ == '__main__':
    import sys
    video_path = sys.argv[1] if len(sys.argv) > 1 else 'match.mp4'
    model_size = sys.argv[2] if len(sys.argv) > 2 else 'yolov8m'
    
    analyzer = SoccerAnalyzer(model_size=model_size)
    
    def progress(frame, total, pct):
        bar = '█' * int(pct * 30) + '░' * (30 - int(pct * 30))
        print(f"\r[{bar}] {pct*100:.1f}% ({frame}/{total})", end='', flush=True)
    
    result = analyzer.analyze_video(video_path, progress_cb=progress)
    print(f"\n✓ Analyzed {len(result.players)} players | "
          f"{len(result.pass_network)} pass connections | "
          f"{len(result.events)} events")
