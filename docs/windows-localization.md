# Windows localization plan

Target the same 13 languages as macOS 1.5.0. Keep Windows command syntax, file names, exit codes and persisted settings compatible.

1. Share embedded UTF-8 resources between WinUI and the CLI. Reuse matching macOS translations and add Windows-specific text. Resolve regional variants, with English as the fallback.
2. Connect all WinUI dialogs, controls and status messages. Check Arabic reading direction and long translations.
3. Localize CLI help, validation, progress, summaries and application-owned errors. Honor LC_ALL, LC_MESSAGES and LANG in order, then Windows UI preferences. Preserve external diagnostic details.
4. Use the same metadata labels and number formats for previews and exports. Mirror thumbnail order and text placement for Arabic.
5. Check key and placeholder parity, build both targets, test CLI language selection and render sample sheets. Manually check WinUI layout at different display scales before release.

## Verification

After [building the Windows CLI](../apps/windows/README.md#development) in Release mode, run the [localization test](../apps/windows/Test-Localization.ps1) from the repository root.

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\apps\windows\Test-Localization.ps1
```

Pass `-Cli` to check a packaged executable. The test compares all 13 [translation tables](../apps/windows/Localization) and exercises CLI help, invalid input, environment precedence and English fallback.

For the visual check, export a two-column sheet from a clip that changes from red to blue. With `de_DE` the red frame should appear on the left. With `ar_SA` it should appear on the right. Verify that dimensions keep their original width and height order and no direction markers are visible. In WinUI, check import, settings, progress, update dialogs and preview at 100% and 150% scaling.
