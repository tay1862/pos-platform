# Kanghan Valley Back Office

The Flutter Web entry point opens the Lao-first Back Office gallery. It includes a responsive catalog and synthetic examples for overview, operations, management, and settings. The sliders button controls language, appearance, reduced motion, and preview states.

From this directory with the pinned SDK:

```sh
flutter pub get --enforce-lockfile
flutter build web --release --no-pub --no-web-resources-cdn
python3 -m http.server 8000 --bind 127.0.0.1 --directory build/web
```

Open `http://127.0.0.1:8000/`. See the [development guide](../../docs/engineering/development.md) for the shared and app-level tests.
