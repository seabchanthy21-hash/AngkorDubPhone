#!/usr/bin/env python3
"""បម្លែង Model បកប្រែ English -> Khmer (Helsinki-NLP/opus-mt-en-mkh) ទៅជា ONNX (INT8)
សម្រាប់ប្រើជាមួយ package `onnx_translation` នៅក្នុង Flutter ១០០% Offline។
"""

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

from onnxruntime.quantization import QuantType, quantize_dynamic


MODEL_ID = "Helsinki-NLP/opus-mt-en-mkh"


def export_and_quantize(work_dir: Path, output_dir: Path) -> None:
    fp32_dir = work_dir / "fp32"
    if fp32_dir.exists():
        shutil.rmtree(fp32_dir)
    fp32_dir.mkdir(parents=True, exist_ok=True)
    output_dir.mkdir(parents=True, exist_ok=True)

    # Export encoder_model.onnx & decoder_model.onnx (non-with-past) matching onnx_translation 0.1.2
    subprocess.run(
        [
            sys.executable,
            "-m",
            "optimum.exporters.onnx",
            "--model",
            MODEL_ID,
            "--task",
            "text2text-generation",
            str(fp32_dir),
        ],
        check=True,
    )

    for onnx_name in ("encoder_model.onnx", "decoder_model.onnx"):
        src = fp32_dir / onnx_name
        dst = output_dir / onnx_name
        if not src.exists():
            raise FileNotFoundError(f"Expected {src} from optimum ONNX export")
        print(f"Quantizing {onnx_name} -> INT8 ({dst})...")
        quantize_dynamic(
            model_input=str(src),
            model_output=str(dst),
            op_types_to_quantize=["MatMul", "Gemm"],
            weight_type=QuantType.QUInt8,
        )
        print(f"Quantized {dst.name}: {dst.stat().st_size // (1024 * 1024)} MB")

    for cfg_name in ("vocab.json", "tokenizer_config.json", "generation_config.json"):
        src = fp32_dir / cfg_name
        if src.exists():
            shutil.copy2(src, output_dir / cfg_name)

    # Ensure generation_config.json exists with eos_token_id=0
    gen_cfg = output_dir / "generation_config.json"
    if not gen_cfg.exists():
        gen_cfg.write_text(json.dumps({"eos_token_id": 0, "pad_token_id": 56074}), encoding="utf-8")


def verify_onnx_translation(output_dir: Path) -> None:
    """ផ្ទៀងផ្ទាត់ Model ONNX ក្នុង Python ដើម្បីធានាថាវាដំណើរការបកប្រែទៅខ្មែរពិត"""
    import numpy as np
    import onnxruntime as ort

    vocab = json.loads((output_dir / "vocab.json").read_text(encoding="utf-8"))
    rev = {v: k for k, v in vocab.items()}

    enc = ort.InferenceSession(str(output_dir / "encoder_model.onnx"))
    dec = ort.InferenceSession(str(output_dir / "decoder_model.onnx"))

    # Tokenize ">>khm<< Hello"
    ids = [vocab[">>khm<<"], vocab.get("▁Hello", vocab.get("▁hello", 1)), 0]
    input_ids = np.array([ids], dtype=np.int64)
    attn = np.ones_like(input_ids, dtype=np.int64)

    enc_out = enc.run(None, {"input_ids": input_ids, "attention_mask": attn})[0]
    dec_ids = [56074]  # pad_token_id
    out_tokens = []
    for _ in range(20):
        dec_in = np.array([dec_ids], dtype=np.int64)
        logits = dec.run(
            None,
            {
                "input_ids": dec_in,
                "encoder_hidden_states": enc_out,
                "encoder_attention_mask": attn,
            },
        )[0]
        next_id = int(np.argmax(logits[0, -1]))
        if next_id == 0:
            break
        dec_ids.append(next_id)
        out_tokens.append(rev.get(next_id, ""))

    text_out = "".join(out_tokens).replace("▁", " ").strip()
    print(f"Verified EN->KM ONNX translation ('Hello'): {text_out}")
    assert len(out_tokens) > 0, "Empty output from English->Khmer ONNX model!"


def main() -> None:
    parser = argparse.ArgumentParser(description="Export English->Khmer OPUS-MT to INT8 ONNX")
    parser.add_argument("--work-dir", type=Path, default=Path(".mt_work"))
    parser.add_argument("--output-dir", type=Path, default=Path("assets/en_khm_mt"))
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()

    export_and_quantize(args.work_dir, args.output_dir)
    if args.verify:
        verify_onnx_translation(args.output_dir)


if __name__ == "__main__":
    main()
