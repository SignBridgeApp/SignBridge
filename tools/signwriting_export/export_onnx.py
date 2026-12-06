"""Export sockeye-text-to-factored-signwriting to two ONNX graphs with explicit decoder state.

encoder.onnx   src_ids (B, L, 1) int64, valid_length (B, 2) int64 -> src_mask (B, H, 1, L) bool, enc_kv_0..5 (L, B, 1024)
decoder.onnx   step_input (B, 5) int64, step (B, 1) int64, src_mask, enc_kv_0..5, self_kv_0..5 (T, B, 1024)
                 -> logits (B, 656), factor_logits_0..3, new_self_kv_0..5 (T+1, B, 1024)

Usage: uv run export_onnx.py [--out onnx]
"""

import argparse
from pathlib import Path

import torch as pt

from reference import load

LAYERS = 6


class Encoder(pt.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model

    def forward(self, src_ids, valid_length):
        m = self.model
        embed = m.embedding_source(src_ids)
        encoded, enc_len, att_mask = m.encoder(embed, valid_length)
        states = m.decoder.init_state_from_encoder(encoded, enc_len)
        return (states[1], *states[2:2 + LAYERS])


class DecoderStep(pt.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model

    def forward(self, step_input, step, src_mask, *kv):
        m = self.model
        states = [step, src_mask, *kv]
        embed = m.embedding_target(step_input.unsqueeze(1))
        out, new_states = m.decoder(embed, states)
        out = out.squeeze(1)
        logits = m.output_layer_module_cached(out)
        factors = [layer(out) for layer in m.factor_output_layers]
        # new_states = [step, mask, enc_kv * 6, self_kv * 6]
        return (logits, *factors, *new_states[2 + LAYERS:])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, default=Path("onnx"))
    args = ap.parse_args()
    args.out.mkdir(exist_ok=True)

    translator, _ = load(1)
    model = translator.models[0].cpu().eval()
    L, B = 9, 1
    src = pt.randint(4, 1000, (B, L, 1))
    valid = pt.tensor([[L, L]])

    enc = Encoder(model).eval()
    with pt.no_grad():
        mask, *enc_kv = enc(src, valid)
    names = ["src_mask"] + [f"enc_kv_{i}" for i in range(LAYERS)]
    pt.onnx.export(
        enc, (src, valid), str(args.out / "encoder.onnx"), input_names=["src_ids", "valid_length"],
        output_names=names, opset_version=17, dynamo=False,
        dynamic_axes={"src_ids": {0: "batch", 1: "src_len"}, "valid_length": {0: "batch"},
                      "src_mask": {0: "batch", 3: "src_len"},
                      **{f"enc_kv_{i}": {0: "src_len", 1: "batch"} for i in range(LAYERS)}},
    )

    dec = DecoderStep(model).eval()
    step_input = pt.tensor([[2, 0, 0, 0, 0]])
    step = pt.zeros(B, 1, dtype=pt.long)
    self_kv = [pt.zeros(0, B, 1024) for _ in range(LAYERS)]
    with pt.no_grad():
        outs = dec(step_input, step, mask, *enc_kv, *self_kv)
    print("decoder outputs", [tuple(o.shape) for o in outs])
    in_names = ["step_input", "step", "src_mask"] + [f"enc_kv_{i}" for i in range(LAYERS)] + [
        f"self_kv_{i}" for i in range(LAYERS)]
    out_names = ["logits"] + [f"factor_logits_{i}" for i in range(4)] + [f"new_self_kv_{i}" for i in range(LAYERS)]
    axes = {"step_input": {0: "batch"}, "step": {0: "batch"}, "src_mask": {0: "batch", 3: "src_len"},
            "logits": {0: "batch"}, **{f"factor_logits_{i}": {0: "batch"} for i in range(4)}}
    for i in range(LAYERS):
        axes[f"enc_kv_{i}"] = {0: "src_len", 1: "batch"}
        axes[f"self_kv_{i}"] = {0: "tgt_len", 1: "batch"}
        axes[f"new_self_kv_{i}"] = {0: "tgt_len_next", 1: "batch"}
    pt.onnx.export(dec, (step_input, step, mask, *enc_kv, *self_kv), str(args.out / "decoder.onnx"),
                   input_names=in_names, output_names=out_names, opset_version=17, dynamo=False,
                   dynamic_axes=axes)
    for f in sorted(args.out.glob("*.onnx")):
        print(f.name, round(f.stat().st_size / 1e6, 1), "MB")


if __name__ == "__main__":
    main()
