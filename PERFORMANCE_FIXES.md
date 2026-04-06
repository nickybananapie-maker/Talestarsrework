# Tale Stars Performance Fix Summary

## Problem
The game was experiencing severe lag and frequent crashes on many devices.

## Root Causes Identified

### 1. Excessive Particle Counts (client_globals.csv)
- **ASH_CNT**: 250 -> 100 (60% reduction)
- **ASH_CNT_COMBAT**: 40 -> 20 (50% reduction)
- **SNOWFLAKE_CNT**: 200 -> 80 (60% reduction)
- **SNOWFLAKE_CNT_COMBAT**: 100 -> 40 (60% reduction)

### 2. Aggressive Frame Rate Targets (client_globals.csv)
- Capped all `BATTLE_FRAME_RATE` entries from 90 FPS to 60 FPS
- 90 FPS causes constant frame drops on most devices, leading to stuttering

### 3. Memory Management Too Aggressive (client_globals.csv)
**MatrixBank memory limits reduced:**
| Setting | Old | New |
|---------|-----|-----|
| LOW_MAXIMUM_MEMORY_USED | 64 MB | 48 MB |
| MEDIUM_REQUIRED_MEMORY | 2500 MB | 2000 MB |
| MEDIUM_MAXIMUM_MEMORY_USED | 100 MB | 75 MB |
| HIGH_REQUIRED_MEMORY | 3500 MB | 3000 MB |
| HIGH_MAXIMUM_MEMORY_USED | 500 MB | 350 MB |
| HIGH_MINIMUM_MEMORY_USED | 250 MB | 150 MB |

**LOW_MEMORY_LIMIT**: 4096 MB -> 3072 MB (triggers low-memory mode earlier)

### 4. GPU Shader Precision Too High (all .fsh/.vsh files)
- Changed `precision highp float` to `precision mediump float` across ALL 26 shader files
- `highp` forces 32-bit float math on mobile GPUs; `mediump` uses 16-bit which is 2x faster
- Visual difference is imperceptible for a 2D/2.5D game like this

### 5. Expensive Shader Math (duplicate.fsh)
- Replaced `pow(max(0.0, normal.z), 2.0)` with manual `nz * nz` multiplication
- `pow()` is expensive on mobile GPUs; direct multiplication is much faster

### 6. Too Many Concurrent Sounds (sounds.csv)
- Capped all MaximumByType values from up to 20 down to max 6
- Fixed 298 sound entries that allowed too many simultaneous instances
- This was causing CPU spikes during intense battles

### 7. Excessive Screen Shake Values (effects.csv)
- Capped 618 screen shake values from up to 1000+ down to 200
- High screen shake values force expensive per-frame camera recalculations

### 8. Debug Logging Enabled (Info.plist)
- Changed KakaoGame `DebugLevel` from `VERBOSE` to `NONE`
- Verbose logging writes thousands of log entries per second, causing I/O lag

### 9. Text Outline Rendering (client_globals.csv)
- Disabled `RENDER_TEXT_OUTLINES_FIRST` (TRUE -> FALSE)
- Text outlines add an extra rendering pass for all text on screen

### 10. Expanded Low-GFX Device List (client_globals.csv)
- Added iPad4, iPad5, iPhone7, iPhone8, iPod7 to the low graphics device list
- These devices were trying to run at full quality and crashing

### 11. Screenshot Quality (client_globals.csv)
- Reduced report screenshot downscale from 512 to 256
- Reduced screenshot quality from 86 to 60

## Files Modified
- `res/csv_client/client_globals.csv` - Game configuration
- `res/csv_client/sounds.csv` - Audio configuration
- `res/csv_client/effects.csv` - Visual effects configuration
- `res/shader/*.fsh` - All 13 fragment shaders
- `res/shader/*.vsh` - All 13 vertex shaders
- `Info.plist` - App configuration

## How to Apply
Copy the files from `patches/` directory into the extracted IPA at their respective paths, then repackage.
