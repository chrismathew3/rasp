# Other people's work in Rasp

Rasp's own code is under the [MIT licence](LICENSE). These parts have licences of their own.

## In the app

**[FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8**, by Fluid Inference, runs the Parakeet speech model. Apache License 2.0. Rasp uses it unchanged, and it has no NOTICE file. Every copy of the app has to include the licence, so `build.sh` puts it in the app, under `Contents/Resources/Licenses`.

**[fastcluster](https://danifold.net/fastcluster.html)**, by Daniel Müllner and Google Inc., comes inside FluidAudio. BSD 2-Clause. Every copy has to include its notice too, so `build.sh` puts that in the same folder.

FluidAudio also has parts for making voices, telling speakers apart and writing out numbers, each with its own licence. Rasp is built without them. Swift still downloads one, NemoTextProcessing, but it doesn't end up in the app.

## Speech models

Neither model is in this repo or in the app. Both are under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), which asks anyone who shares one to credit its makers, link to the licence and say what was changed.

**[Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)**, by NVIDIA. Rasp downloads it when you press the button, in the [Core ML version](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) that Fluid Inference converted from NVIDIA's.

**Fluid Parakeet Pro**, by Fluid Inference, comes with FluidVoice. Rasp copies it only from a Mac that already has it. The credit that comes with it: "Fine-tuned from NVIDIA Parakeet TDT 0.6B v3 with one extra block between subsampling and the first Conformer layer. Its decoder and joint are Moondream Parakeet Ultra's." [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra), by Moondream, is under CC BY 4.0 too.
