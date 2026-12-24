"""Unpacks headers (and, from the two wheels, the libraries) for build-mpv.sh."""
import io, os, sys, tarfile, zipfile
from compression import zstd

out = sys.argv[1]


def save(rel, data):
    path = os.path.join(out, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


def safe(name):
    return ".." not in name.split("/") and not name.startswith("/")


for path in sys.argv[2:]:
    base = os.path.basename(path)
    if base.endswith(".conda"):
        with zipfile.ZipFile(path) as z:
            inner = next(n for n in z.namelist() if n.startswith("pkg-"))
            with tarfile.open(fileobj=io.BytesIO(zstd.decompress(z.read(inner)))) as t:
                for m in t:
                    if m.isfile() and m.name.startswith("include/") and safe(m.name):
                        save(m.name, t.extractfile(m).read())
    elif base.startswith(("vapoursynth", "open_svpflow")):
        with zipfile.ZipFile(path) as z:
            for n in z.namelist():
                name = os.path.basename(n)
                if n.startswith("vapoursynth/include/") and name:
                    save("include/" + name, z.read(n))
                elif name.startswith(("libvapoursynth", "libfftw3f", "libsvpflow")) and name.endswith(".dylib"):
                    save("lib/" + name, z.read(n))
                elif name == "mvtools.dylib":
                    save("lib/libmvtools.dylib", z.read(n))
                elif "/licenses/" in n and name:
                    save("licenses/" + base.split("-")[0] + "-" + name, z.read(n))
    elif base.startswith("libbluray"):
        with tarfile.open(path) as t:
            for m in t:
                parts = m.name.split("/")
                if m.isfile() and "src" in parts and m.name.endswith((".h", ".h.in")):
                    data = t.extractfile(m).read()
                    if parts[-1] == "bluray-version.h.in":
                        for k, v in (("MAJOR", "1"), ("MINOR", "4"), ("MICRO", "0")):
                            data = data.replace(f"@BLURAY_VERSION_{k}@".encode(), v.encode())
                        save("include/libbluray/bluray-version.h", data)
                    elif parts[-1] in ("bluray.h", "filesystem.h", "keys.h", "log_control.h", "meta_data.h",
                                       "overlay.h", "player_settings.h", "clpi_data.h"):
                        save("include/libbluray/" + parts[-1], data)
