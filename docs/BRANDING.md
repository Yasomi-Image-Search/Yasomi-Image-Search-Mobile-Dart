# Original Android launch branding

The API24–30 launch background now places the original Yasomi Y/discovery-spark
vector at144dp in the center of the AMOLED black window. Both existing drawable
resource variants use the same bounded layer composition; day/night normal-window
backgrounds are explicitly black while Flutter starts.

API31+ already uses the original `yasomi_mark` through the platform splash theme;
that path remains separate. Adaptive launcher and API33 monochrome marks are also
original project resources. This change replaces template black-only legacy
launch drawables rather than claiming all previous splash branding was absent.

The composition uses the supported width/height/gravity attributes of
[Android LayerDrawable](https://developer.android.com/reference/android/graphics/drawable/LayerDrawable)
and the existing native launch theme. Android packaging/resource compilation and
actual emulator launch run on GitHub Actions. Current runtime tests use API35
x86_64; they do not prove execution on every older Android version. The legacy
resources must pass the exact-source platform build before being qualified.