#!/usr/bin/env python3
"""បម្លែង Model សំឡេងខ្មែរ Meta MMS-TTS (facebook/mms-tts, khm) ទៅជាទម្រង់ ONNX
សម្រាប់ប្រើប្រាស់ Offline ១០០% ជាមួយ sherpa_onnx លើ iPhone 12 Pro (iOS) និង Android។
"""

import argparse
import os
import subprocess
import sys
import urllib.request
from pathlib import Path
from typing import Any, Dict

import onnx
import torch


MMS_BASE_URL = "https://huggingface.co/facebook/mms-tts/resolve/main/models/khm"


def download_file(url: str, dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 0:
        return
    print(f"Downloading {url} -> {dest}")
    urllib.request.urlretrieve(url, str(dest))


def ensure_mms_repo(work_dir: Path) -> Path:
    mms_dir = work_dir / "MMS"
    if not mms_dir.exists():
        subprocess.run(
            ["git", "clone", "--depth", "1", "https://huggingface.co/spaces/mms-meta/MMS", str(mms_dir)],
            check=True,
        )

    mono_dir = mms_dir / "vits" / "monotonic_align"
    # Build Cython monotonic_align extension needed by VITS inference
    has_so = any(mono_dir.glob("core*.so")) or any(mono_dir.glob("core*.pyd"))
    if not has_so:
        subprocess.run([sys.executable, "setup.py", "build"], cwd=str(mono_dir), check=True)
        for ext in (mono_dir / "build").rglob("core*"):
            if ext.is_file() and ext.suffix in (".so", ".pyd"):
                ext.replace(mono_dir / ext.name)

    init_file = mono_dir / "__init__.py"
    init_text = init_file.read_text(encoding="utf-8")
    if ".monotonic_align.core" in init_text:
        init_file.write_text(
            init_text.replace(".monotonic_align.core", ".core"),
            encoding="utf-8",
        )
    return mms_dir


def add_meta_data(filename: Path, meta_data: Dict[str, Any]) -> None:
    """បញ្ចូល Metadata ចូលក្នុង ONNX ដើម្បីឱ្យ sherpa_onnx ស្គាល់ប្រភេទ VITS MMS និង Sample Rate"""
    model = onnx.load(str(filename))
    for key, value in meta_data.items():
        meta = model.metadata_props.add()
        meta.key = key
        meta.value = str(value)
    onnx.save(model, str(filename))


def generate_tokens_txt(vocab_path: Path, tokens_path: Path) -> None:
    """បម្លែង vocab.txt ទៅជា tokens.txt (រក្សាទុកដកឃ្លា space ឱ្យត្រឹមត្រូវ)"""
    lines = vocab_path.read_text(encoding="utf-8").splitlines()
    with tokens_path.open("w", encoding="utf-8") as f:
        for idx, token in enumerate(lines):
            f.write(f"{token} {idx}\n")


def export_model(work_dir: Path, output_dir: Path) -> None:
    work_dir.mkdir(parents=True, exist_ok=True)
    output_dir.mkdir(parents=True, exist_ok=True)

    ckpt_path = work_dir / "G_100000.pth"
    config_path = work_dir / "config.json"
    vocab_path = work_dir / "vocab.txt"

    download_file(f"{MMS_BASE_URL}/G_100000.pth", ckpt_path)
    download_file(f"{MMS_BASE_URL}/config.json", config_path)
    download_file(f"{MMS_BASE_URL}/vocab.txt", vocab_path)

    mms_dir = ensure_mms_repo(work_dir)
    sys.path.insert(0, str(mms_dir))
    sys.path.insert(0, str(mms_dir / "vits"))

    import utils  # type: ignore
    from models import SynthesizerTrn  # type: ignore

    class OnnxModel(torch.nn.Module):
        def __init__(self, model: SynthesizerTrn):
            super().__init__()
            self.model = model

        def forward(
            self,
            x,
            x_lengths,
            noise_scale=0.667,
            length_scale=1.0,
            noise_scale_w=0.8,
        ):
            return self.model.infer(
                x=x,
                x_lengths=x_lengths,
                noise_scale=noise_scale,
                length_scale=length_scale,
                noise_scale_w=noise_scale_w,
            )[0]

    symbols = [line.rstrip("\r\n") for line in vocab_path.read_text(encoding="utf-8").splitlines()]
    hps = utils.get_hparams_from_file(str(config_path))
    net_g = SynthesizerTrn(
        len(symbols),
        hps.data.filter_length // 2 + 1,
        hps.train.segment_size // hps.data.hop_length,
        n_speakers=hps.data.n_speakers,
        **hps.model,
    ).to("cpu")
    net_g.eval()
    utils.load_checkpoint(str(ckpt_path), net_g, None)

    wrapper = OnnxModel(net_g)
    wrapper.eval()

    dummy_x = torch.randint(low=0, high=len(symbols), size=(1, 20), dtype=torch.int64)
    dummy_len = torch.tensor([dummy_x.size(1)], dtype=torch.int64)
    dummy_noise_scale = torch.tensor([0.667], dtype=torch.float32)
    dummy_length_scale = torch.tensor([1.0], dtype=torch.float32)
    dummy_noise_scale_w = torch.tensor([0.8], dtype=torch.float32)

    onnx_out = output_dir / "model.onnx"
    tokens_out = output_dir / "tokens.txt"

    with torch.no_grad():
        torch.onnx.export(
            wrapper,
            (dummy_x, dummy_len, dummy_noise_scale, dummy_length_scale, dummy_noise_scale_w),
            str(onnx_out),
            opset_version=13,
            input_names=["x", "x_length", "noise_scale", "length_scale", "noise_scale_w"],
            output_names=["y"],
            dynamic_axes={
                "x": {0: "N", 1: "L"},
                "x_length": {0: "N"},
                "y": {0: "N", 2: "T"},
            },
        )

    meta_data = {
        "model_type": "vits",
        "comment": "mms",
        "url": "https://huggingface.co/facebook/mms-tts/tree/main",
        "add_blank": int(hps.data.add_blank),
        "language": "khm",
        "frontend": "characters",
        "n_speakers": int(hps.data.n_speakers),
        "sample_rate": int(hps.data.sampling_rate),
    }
    add_meta_data(onnx_out, meta_data)
    generate_tokens_txt(vocab_path, tokens_out)
    print(f"Exported Khmer TTS ONNX model -> {onnx_out} ({onnx_out.stat().st_size // (1024 * 1024)} MB)")


def verify_with_sherpa(output_dir: Path) -> None:
    """ផ្ទៀងផ្ទាត់ Model ដែលទើបបម្លែងជាមួយ sherpa_onnx មុនបញ្ចូលក្នុង iOS IPA"""
    import sherpa_onnx  # type: ignore

    tts_config = sherpa_onnx.OfflineTtsConfig(
        model=sherpa_onnx.OfflineTtsModelConfig(
            vits=sherpa_onnx.OfflineTtsVitsModelConfig(
                model=str(output_dir / "model.onnx"),
                tokens=str(output_dir / "tokens.txt"),
            ),
            provider="cpu",
            num_threads=2,
        )
    )
    tts = sherpa_onnx.OfflineTts(tts_config)
    audio = tts.generate("សួស្តី", sid=0, speed=1.0)
    assert len(audio.samples) > 0, "Sherpa-ONNX returned empty Khmer audio!"
    print(f"Verified Khmer ONNX TTS: sample_rate={audio.sample_rate}, samples={len(audio.samples)}")


def main() -> None:
    parser = argparse.ArgumentParser(description="Export Khmer MMS-TTS to Sherpa-ONNX format")
    parser.add_argument("--work-dir", type=Path, default=Path(".mms_work"))
    parser.add_argument("--output-dir", type=Path, default=Path("assets/khmer_tts"))
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()

    export_model(args.work_dir, args.output_dir)
    if args.verify:
        verify_with_sherpa(args.output_dir)


if __name__ == "__main__":
    main()
