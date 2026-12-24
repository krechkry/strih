# Name, art and brand

The Bombocut **source code** is licensed under the GNU General Public License v3 (see `LICENSE`).

The **brand and art are not**. These stay © Krystof Krechler, all rights reserved, and are not covered by the GPL:

- The name **BOMBOCUT** / Bombocut and the "Made with BOMBOCUT" mark
- The app icon (`Bombocut/Assets.xcassets/AppIcon.appiconset`)
- The meme cast and the green guy, as drawings, code-generated art and animations (`art/memes`, `Bombocut/Editor/MemeArt.swift` and the art it draws)
- Bombo, the in-app guide: its name, the speech bubble icon with its lime smiling face and the lime ball with eyes (`Bombocut/Helper/BomboIcon.swift`, `Bombocut/Helper/HelperBall.swift` and the art they draw)
- The end card (`Bombocut/Resources/EndCard.mp4`), including the voice
- Store art and footage (`art/store`, `art/icon`)
- Voice recordings (`bench/audio`)

## Forks

You are welcome to fork, study and change the code under the GPL. If you publish a fork:

- give it a different name and icon,
- remove or replace the art listed above,
- don't present it as Bombocut or as made by Krystof Krechler.

## App Store

The official app is on the App Store as BOMBOCUT: one purchase, no subscription. Building it yourself is fine; buying it supports the work.

## Third-party parts

Bundled third-party code, models, fonts and LUTs keep their own licenses: FluidAudio (Apache 2.0), ZIPFoundation (MIT), DeepFilterNet3 Core ML (Apache 2.0 / MIT), Bergamot translator (MPL 2.0), fonts (SIL OFL / Apache 2.0, see `Bombocut/Fonts`), Log LUTs made with Spectral Film LUT (MIT). Speech and translation models are downloaded at runtime under their own terms.

On the Mac, telling voices apart uses models that are downloaded at runtime, all under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/): [speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1) by pyannote, the speaker embedding model voxceleb-resnet34-LM by [WeSpeaker](https://github.com/wenet-e2e/wespeaker), and PLDA parameters by Brno University of Technology, BUT Speech@FIT. The files are modified: [Core ML conversions by Fluid Inference](https://huggingface.co/FluidInference/speaker-diarization-coreml). FluidAudio contains VBx (Brno University of Technology, Apache 2.0) and fastcluster (Daniel Müllner and Google Inc., BSD 2-Clause, the notice is in `Mac/App/Credits.swift`). Please cite:

- Plaquet, Bredin: Powerset multi-class cross entropy loss for neural speaker diarization. Interspeech 2023.
- Wang et al.: WeSpeaker: a research and production oriented speaker embedding learning toolkit. ICASSP 2023.
- Landini et al.: Bayesian HMM clustering of x-vector sequences (VBx) in speaker diarization: theory, implementation and analysis on standard tasks. Computer Speech & Language, 2022.
