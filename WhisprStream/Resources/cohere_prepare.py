"""Prepare Cohere Transcribe 2 from one pinned, app-private BF16 snapshot."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import tempfile

REVISION = "9a3e4a35285e4d7a390bd632bc6a90c871fc7531"
FILES = {
    "config.json": "ef82fbeab78cb16d616784ca68a0b718c1fefde75bb22de1703fb7a9fa006a68",
    "processor_config.json": "c6b8badb39b4621af0348edf9c2fca088ff178d8b6e664933c5023ced493b773",
    "tokenizer.json": "e1d0e811976d86979b8d4320d26b52c626b45588b1d9bb39846613bdb054fee5",
    "tokenizer_config.json": "9acb489676f6933e83f121cb0974d1f055b283dca5b7bf7c99cc647c7942abc3",
    "model.safetensors": "fa297096a0ca09110b7d21c89a8987ed5e8bfbd377809221dd45f0da11319e30",
}
SOURCE = "Cohere-BF16"
OUTPUT_MB = {4: 1650, 6: 2150, 8: 2650}


def status(message):
    print(json.dumps(dict(type="stage", message=message)), flush=True)


def matches(path, digest):
    if not path.is_file() or path.is_symlink():
        return False
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest() == digest


def ensure_source(source, bits):
    status("Checking BF16…")
    missing = [name for name, digest in FILES.items() if not matches(source / name, digest)]
    required = (OUTPUT_MB[bits] + 300 + (4300 if "model.safetensors" in missing else 0)) * 10**6
    if shutil.disk_usage(source.parent).free < required:
        raise ValueError(f"Free at least {required / 1e9:.2f} GB to prepare this model.")
    if missing:
        os.environ["HF_HUB_DISABLE_XET"] = "1"
        from huggingface_hub import hf_hub_download

        for name in missing:
            status("Downloading BF16 (4.3 GB)…" if name.endswith("safetensors") else "Downloading configuration…")
            hf_hub_download("CohereLabs/cohere-transcribe-2.0", name, revision=REVISION,
                            local_dir=source, force_download=True)
            status("Verifying BF16…")
            if not matches(source / name, FILES[name]):
                raise ValueError(f"Checksum mismatch for {name}. Please retry.")


def quantize(source, stage, bits):
    import mlx.core as mx
    import mlx.nn as nn
    from mlx.utils import tree_flatten
    from mlx_audio.stt.utils import load_model

    mx.set_cache_limit(256 * 1024**2)
    status(f"Quantizing to {bits}-bit…")
    model = load_model(source, strict=True)
    q = dict(bits=bits, group_size=64, mode="affine")

    def eligible(path, module):
        return (hasattr(module, "to_quantized") and model.model_quant_predicate(path, module)
                and module.weight.shape[-1] % q["group_size"] == 0)

    nn.quantize(model, **q, class_predicate=eligible)
    weights = dict(tree_flatten(model.parameters()))
    if sum(k.endswith(".scales") for k in weights) != 571:
        raise ValueError("Unexpected Cohere layer count. Check the mlx-audio version.")
    for name in FILES:
        if name.endswith(".json"):
            shutil.copyfile(source / name, stage / name)
    config = json.loads((stage / "config.json").read_text())
    config.update(quantization=q, quantization_config=q)
    (stage / "config.json").write_text(json.dumps(config, indent=2))
    mx.save_safetensors(str(stage / "model.safetensors"), weights, metadata={"format": "mlx"})
    del weights, model
    mx.clear_cache()
    status("Validating model…")
    load_model(stage, strict=True)


def prepare(root, operation):
    root.mkdir(parents=True, exist_ok=True)
    source = root / SOURCE
    with (root / ".cohere.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("Another Cohere model operation is running.") from None
        if source.is_symlink():
            raise ValueError("The BF16 cache cannot be a symbolic link.")
        # Only own our dedicated cache. Never remove a pre-existing user folder.
        marker = source / ".whisprstream-source"
        if source.exists() and not marker.is_file():
            raise ValueError(f"Unmanaged cache folder: {source}. Move it before continuing.")
        if operation == "clear":
            if source.exists():
                shutil.rmtree(source)
            return
        bits = int(operation)
        target = root / f"Cohere Transcribe 2.0 {bits}-bit"
        if target.exists():
            raise ValueError(f"Folder already exists. Check {target} before trying again.")
        source.mkdir(exist_ok=True)
        marker.touch()
        ensure_source(source, bits)
        with tempfile.TemporaryDirectory(dir=root, prefix=".cohere-") as tmp:
            stage = Path(tmp) / "model"
            stage.mkdir()
            quantize(source, stage, bits)
            stage.rename(target)


def cancel(*_):
    raise SystemExit(1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("operation", choices=["4", "6", "8", "clear"])
    args = parser.parse_args()
    signal.signal(signal.SIGTERM, cancel)
    try:
        prepare(args.root.resolve(), args.operation)
    except Exception as exc:
        print(json.dumps(dict(type="error", message=str(exc))), flush=True)
        raise SystemExit(1)
