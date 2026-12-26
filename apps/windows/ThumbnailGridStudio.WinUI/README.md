# Thumbnail Grid Studio (WinUI 3)

Diese Windows-App portiert die Kernidee der Swift-Version nach WinUI 3 und .NET:

- Mehrere Videos laden
- Metadaten über `ffprobe` lesen
- Frames über `ffmpeg` extrahieren
- Kontaktbögen als `JPG` oder `PNG` exportieren

## Voraussetzungen

- Windows 10/11
- .NET 10 SDK
- WinUI Workload (Visual Studio 2022 mit Windows App SDK)

## FFmpeg einbinden

Die App sucht in dieser Reihenfolge:

1. `THUMBNAIL_GRID_STUDIO_FFMPEG` / `THUMBNAIL_GRID_STUDIO_FFPROBE`
2. `Tools\win-x64\` oder `Tools\win-arm64\` (im App-Ausgabeverzeichnis)
3. System-`PATH`

Für Windows x64 enthält das Projekt FFmpeg und FFprobe 9.1 in `Tools/win-x64`. Beide Programme verwenden die DLLs aus demselben Ordner. GUI und CLI teilen sich diese Dateien im veröffentlichten Paket.

Mit diesem Skript lassen sich die Tools wiederherstellen. Es prüft vor dem Entpacken die SHA-256-Prüfsumme. Für einen ARM64-Build zuerst das Skript mit `-Architecture win-arm64` ausführen. Mit `-ArchivePath` lässt sich ein bereits heruntergeladenes ZIP verwenden.

```powershell
powershell -ExecutionPolicy Bypass -File .\Scripts\download-ffmpeg.ps1 -Architecture win-x64
```

## Starten

```powershell
powershell -ExecutionPolicy Bypass -File ..\build-winui.ps1 -Configuration Release -Platform x64
dotnet run --project .\ThumbnailGridStudio.WinUI.csproj
```
