# tool/

| Folder | What |
|---|---|
| `release/` | `build_web.sh` (the web app), `phone_install.sh` (the owner's phone build) |
| `test/` | `test_responsive_all.sh` (responsive matrix), `test_crawl.sh` |
| `store/` | store and social media: screenshots and listing images, the app icon, previews, reels; `media/` holds hand-taken recitation shots |
| `quran_data/`, `quran_db/`, `quran_engine/` | building the bundled Quran databases and Mushaf pages |
| `adhan/`, `athkar/`, `duas/`, `l10n/`, `widgets/`, `ios/`, `onnxruntime/` | data and build helpers for those features |
| `acoustic_verification/` | the recitation model: evaluation, and `model_work/` (training; not in git) |

Store accounts' API tools live outside git in `ios-signing/tools/` and `play-signing/tools/`.
