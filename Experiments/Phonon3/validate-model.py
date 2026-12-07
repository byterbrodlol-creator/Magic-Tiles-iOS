"""Independent, fail-closed numerical check against original Demucs.
This is a conversion check, not a separation quality benchmark."""
import argparse
import json
import wave
from pathlib import Path
import numpy as np
import torch
import coremltools as ct
from demucs.pretrained import get_model

RATE = 44100
FRAMES = round(7.8 * RATE)
ORDER = ["vocals", "drums", "bass", "other"]

def fixture():
    t = np.arange(FRAMES, dtype=np.float64) / RATE
    rng = np.random.default_rng(8149)
    pulse = np.exp(-np.mod(t, .5) * 28)
    bass = .12 * np.sin(2*np.pi*55*t) * (.5+.5*pulse)
    drums = .07 * rng.standard_normal(FRAMES) * np.exp(-np.mod(t, .25)*90)
    melody = .09 * np.sin(2*np.pi*(330*t+2*np.sin(t))) * (.65+.35*np.sin(2*np.pi*.7*t))
    voice_like = .08 * (np.sin(2*np.pi*220*t)+.35*np.sin(2*np.pi*440*t)) * np.maximum(0,np.sin(2*np.pi*.8*t))
    mix = np.stack([bass+drums+melody+voice_like, bass+.7*drums-.5*melody+voice_like])
    pcm = np.round(np.clip(mix,-.99,.99)*32767).astype("<i2")
    return pcm, pcm.astype(np.float32)/32768

def rms(x):
    return float(np.sqrt(np.mean(np.square(x,dtype=np.float64))))

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory",type=Path)
    root = parser.parse_args().directory
    torch.set_num_threads(2)
    torch.manual_seed(8149)
    original = get_model("htdemucs").models[0].eval()
    original.use_train_segment = False
    indices = [original.sources.index(name) for name in ORDER]
    model = ct.models.MLModel(str(root/"PhononDemucs.mlpackage"),compute_units=ct.ComputeUnit.CPU_AND_GPU)
    pcm, signal = fixture()
    report = []
    for name, mix in [("synthetic",signal),("silence",np.zeros_like(signal))]:
        with torch.no_grad():
            reference = original(torch.from_numpy(mix[None]))[:,indices].cpu().numpy()
        actual = np.asarray(model.predict({"audio":mix[None]})["sources"],dtype=np.float32)
        if reference.shape != (1,4,2,FRAMES) or actual.shape != reference.shape or not np.isfinite(actual).all() or not np.isfinite(reference).all():
            raise RuntimeError(f"{name}: invalid output tensor")
        errors = []
        for i,stem in enumerate(ORDER):
            ref, pred = reference[0,i], actual[0,i]
            error = rms(pred-ref)
            limit = max(.004, .35*rms(ref))
            if error>limit:
                raise RuntimeError(f"{name}/{stem}: RMS error {error:.6f} exceeds {limit:.6f}")
            errors.append({"stem":stem,"referenceRMS":rms(ref),"outputRMS":rms(pred),"errorRMS":error,"limit":limit})
        if name=="synthetic" and rms(actual)<.001:
            raise RuntimeError("Model produced near-zero output on non-silent input")
        if name=="silence" and rms(actual)>.004:
            raise RuntimeError("Model hallucinated substantial audio on silence")
        report.append({"case":name,"stems":errors})
    with wave.open(str(root/"fixture.wav"),"wb") as w:
        w.setnchannels(2);w.setsampwidth(2);w.setframerate(RATE)
        w.writeframes(np.concatenate([pcm,pcm[:,:RATE*2]],axis=1).T.copy().tobytes())
    (root/"validation.json").write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps(report,indent=2))
if __name__=="__main__":
    main()
