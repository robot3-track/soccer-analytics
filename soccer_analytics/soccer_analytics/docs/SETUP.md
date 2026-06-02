# ⚽ Soccer Analytics — Full Setup Guide

## System Overview

```
┌─────────────────────────────────────────────────────────────┐
│  FLUTTER APP (Android APK / iOS IPA)                        │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐  │
│  │  Pitch   │  │ Heatmap  │  │ Players  │  │ Passes   │  │
│  │ Tracking │  │  View    │  │   List   │  │ Network  │  │
│  └────┬─────┘  └──────────┘  └──────────┘  └──────────┘  │
│       │ WebSocket / REST API                                 │
└───────┼─────────────────────────────────────────────────────┘
        │
┌───────▼─────────────────────────────────────────────────────┐
│  PYTHON BACKEND (Run on PC/Mac/Linux/Cloud)                  │
│  FastAPI + WebSocket Server (port 8000)                      │
│  ┌────────────┐  ┌─────────────┐  ┌────────────────────┐   │
│  │  YOLOv8/11 │  │  ByteTrack  │  │  Team Classifier   │   │
│  │  Detection │  │  Tracking   │  │  (K-Means/HSV)     │   │
│  └────────────┘  └─────────────┘  └────────────────────┘   │
│  ┌─────────────┐  ┌────────────┐  ┌────────────────────┐   │
│  │   Homography│  │  Heatmap   │  │   Pass Network     │   │
│  │  Pitch Map  │  │  Generator │  │   Builder          │   │
│  └─────────────┘  └────────────┘  └────────────────────┘   │
└─────────────────────────────────────────────────────────────┘
```

---

## Part 1: Backend Setup (Python)

### Requirements
- Python 3.10+
- CUDA GPU recommended (runs on CPU too, slower)
- 8GB+ RAM

### Install

```bash
# Clone / navigate to backend directory
cd soccer_analytics/

# Create virtual environment
python -m venv venv
source venv/bin/activate   # Windows: venv\Scripts\activate

# Install dependencies
pip install ultralytics fastapi uvicorn websockets python-multipart \
            opencv-python scikit-learn numpy scipy

# Optional: GPU acceleration
pip install torch torchvision torchaudio --index-url https://download.pytorch.org/whl/cu121
```

### Run the Server

```bash
# From the soccer_analytics directory
uvicorn backend.server:app --host 0.0.0.0 --port 8000 --reload

# Server will be available at:
#   REST API:  http://YOUR_IP:8000
#   WebSocket: ws://YOUR_IP:8000/ws/stream
#   API Docs:  http://YOUR_IP:8000/docs
```

### Find Your Local IP (for mobile app to connect)

```bash
# macOS / Linux
ifconfig | grep "inet "

# Windows
ipconfig

# Look for your LAN IP: e.g., 192.168.1.105
# Enter this in the Flutter app Settings → Backend URL
```

### Test via CLI

```bash
# Analyze a local video
python -m backend.analyzer path/to/match.mp4 yolov8m

# Output: output/analysis.json with all stats
```

---

## Part 2: Flutter App (Android APK + iOS IPA)

### Requirements
- Flutter SDK 3.22+
- Android: Android SDK / Android Studio
- iOS: macOS with Xcode 15+ (for IPA)

### Install Flutter
```bash
# Download SDK
git clone https://github.com/flutter/flutter.git -b stable

# Add to PATH
export PATH="$PATH:/path/to/flutter/bin"

# Verify
flutter doctor
```

### Build Android APK

```bash
cd soccer_analytics/flutter_app/

# Install dependencies
flutter pub get

# Debug APK (for testing)
flutter build apk --debug

# Release APK (install on any Android device)
flutter build apk --release
# → Output: build/app/outputs/flutter-apk/app-release.apk

# Install directly on connected Android device
flutter install
```

### Build iOS IPA (macOS only)

```bash
# On macOS with Xcode
flutter build ios --release

# Archive in Xcode for App Store or Ad Hoc distribution
# Or use: flutter build ipa --release
# → Output: build/ios/ipa/soccer_analytics.ipa
```

### Android: Enable Installation from Unknown Sources

On the Android device:
1. Settings → Security → Install Unknown Apps
2. Enable for your file manager
3. Transfer the APK and install

---

## Part 3: Android Permissions Setup

Edit `android/app/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE"/>
<uses-permission android:name="android.permission.READ_MEDIA_VIDEO"/>
<uses-permission android:name="android.permission.CAMERA"/>
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
```

---

## Part 4: iOS Permissions Setup

Edit `ios/Runner/Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>Camera access for live match recording</string>
<key>NSPhotoLibraryUsageDescription</key>
<string>Access to select match videos from photo library</string>
<key>NSLocalNetworkUsageDescription</key>
<string>Connect to local analytics server</string>
```

---

## Part 5: Workflow

### Analyzing a Local File
1. Open the app → tap **+** (top right)
2. Select **Open local file**
3. Choose your soccer video (.mp4, .mov, .avi, .mkv)
4. Video uploads to your Python backend
5. Progress bar shows analysis status
6. Results auto-load when complete

### Analyzing a URL
1. Open the app → tap **+**
2. Select **Analyze from URL**
3. Paste any video URL (direct link to .mp4)
4. Backend downloads and analyzes

### Live Streaming (Real-time)
The WebSocket stream delivers live frame data for low-latency viewing.
Connect with the WebSocket endpoint for frame-by-frame player tracking.

---

## Part 6: Model Selection Guide

| Model     | Speed  | Accuracy | Best For                        |
|-----------|--------|----------|---------------------------------|
| yolov8n   | ★★★★★ | ★★☆    | Live preview, weak GPU          |
| yolov8s   | ★★★★  | ★★★    | Balanced real-time              |
| yolov8m   | ★★★   | ★★★★   | **Recommended** for match files |
| yolov8x   | ★★    | ★★★★★  | Maximum accuracy, post-match    |
| yolo11n   | ★★★★★ | ★★★    | YOLOv11 fast option             |
| yolo11m   | ★★★   | ★★★★★  | YOLOv11 maximum accuracy        |

---

## Part 7: Improving Accuracy

### Team Color Calibration
The automatic HSV K-Means clustering works for most jersey colors.
For difficult cases (similar colors), manually specify team colors in `analyzer.py`:

```python
# Override automatic classification
team_clf.team_colors = [
    [10, 150, 200],  # Team A: Red jersey (HSV)
    [110, 120, 180], # Team B: Blue jersey (HSV)
]
team_clf.fitted = True
```

### Pitch Homography (Perspective Correction)
For accurate speed/distance, provide real pitch corner coordinates:

```python
# In PitchMapper.__init__, replace approximate points:
src = np.float32([
    [123, 45],    # Top-left corner flag (pixel)
    [1156, 38],   # Top-right corner flag
    [1210, 690],  # Bottom-right corner flag
    [68, 695],    # Bottom-left corner flag
])
```
Use the video's corner flags as reference points.

### Fine-tuning with Soccer-Specific Models
For maximum accuracy, fine-tune on soccer data:

```bash
# Download a soccer tracking dataset (e.g., DFL Bundesliga from Roboflow)
# Fine-tune YOLOv8
python -c "
from ultralytics import YOLO
model = YOLO('yolov8m.pt')
model.train(data='soccer.yaml', epochs=50, imgsz=1280, batch=8)
"
```

---

## Part 8: API Reference

```
POST  /analyze/upload         Upload video file for analysis
POST  /analyze/url            Analyze video from URL
GET   /results/{key}          Full analysis JSON
GET   /heatmap/{key}/{team}   Heatmap grid (0=team A, 1=team B)
GET   /player/{key}/{id}/stats  Single player stats
GET   /pass_network/{key}     Pass network edges
GET   /tactical_report/{key}/{id}  Text tactical report

WS    /ws/stream              Real-time frame data
WS    /ws/analysis_progress   Progress updates
```

---

## Part 9: Cloud Deployment (Optional)

To make the backend accessible from anywhere (not just LAN):

### Option A: Google Cloud Run
```bash
# Build Docker image
docker build -t soccer-analytics .
docker push gcr.io/YOUR_PROJECT/soccer-analytics
gcloud run deploy soccer-analytics --image gcr.io/YOUR_PROJECT/soccer-analytics --port 8000
```

### Option B: RunPod / Vast.ai (GPU)
Most cost-effective for GPU inference. Deploy the backend as a Docker container
with the provided Dockerfile. Update the app's server URL to the cloud endpoint.

### Dockerfile
```dockerfile
FROM python:3.11-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt
COPY backend/ backend/
CMD ["uvicorn", "backend.server:app", "--host", "0.0.0.0", "--port", "8000"]
```

---

## Feature Roadmap

- [ ] On-device YOLOv8 (TensorFlow Lite / Core ML) — no server needed
- [ ] Live camera recording + real-time tracking
- [ ] Formation recognition (4-4-2, 4-3-3 etc.)
- [ ] Event detection (goals, offsides, fouls via referee detection)
- [ ] Player identification via jersey numbers (OCR)
- [ ] xG model trained on shot distance + angle + body part
- [ ] Comparison across multiple matches
- [ ] Export to PDF / CSV / video overlay
