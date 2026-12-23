Speech model used by Bombocut for Android to make captions on the phone (files unchanged from the source below).

- Parakeet TDT 0.6B v3 by NVIDIA, CC BY 4.0: https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3
- Parakeet Ultra by Moondream (re-training of the model above), CC BY 4.0: https://huggingface.co/moondream/parakeet-ultra
- sherpa-onnx int8 conversion by tpmaerk, CC BY 4.0: https://huggingface.co/tpmaerk/parakeet-ultra-sherpa-onnx-int8

License: Creative Commons Attribution 4.0, https://creativecommons.org/licenses/by/4.0/

## Czech word list (captions spelling, app/src/main/assets/cs-words.dat, gzip)

49,756 Czech words used to turn Polish and Slovak spellings in captions into Czech ones: words seen at least 200 times
in Hermit Dave's FrequencyWords (2018 Czech list, built from OpenSubtitles 2018), Czech letters only.
- FrequencyWords by Hermit Dave: https://github.com/hermitdave/FrequencyWords (content CC BY-SA 4.0)
- Source corpus: OpenSubtitles 2018, http://opus.nlpl.eu/OpenSubtitles2018.php
License: Creative Commons Attribution-ShareAlike 4.0, https://creativecommons.org/licenses/by-sa/4.0/

## Noise removal (Speech > Remove noise, assets/speech/gtcrn_simple.onnx)

GTCRN, a 0.5 MB speech enhancement model, used unchanged from sherpa-onnx's release, runs on the phone (nothing is sent anywhere).
- GTCRN by Xiaobin Rong et al.: https://github.com/Xiaobin-Rong/gtcrn (MIT)
- ONNX export by sherpa-onnx (k2-fsa): https://github.com/k2-fsa/sherpa-onnx/releases/tag/speech-enhancement-models
Fetched at build time into app/libs (checked by SHA-256), not kept in git.

## Subject mask (Mask > People / Main subject, assets/matting)

Two small models, used unchanged, run on the phone with ONNX Runtime (nothing is sent anywhere). Fetched at build
time into app/libs from their authors' releases (checked by SHA-256), not kept in git.
- People: Robust Video Matting, MobileNetV3, fp32 ONNX (15 MB) by Shanchuan Lin et al.:
  https://github.com/PeterL1n/RobustVideoMatting (GPL-3.0)
- Main subject: U2-Net-p (4.6 MB) by Xuebin Qin et al.: https://github.com/xuebinqin/U-2-Net (Apache-2.0),
  ONNX file from rembg's release: https://github.com/danielgatis/rembg/releases/tag/v0.0.0
- Custom (painted objects): EfficientSAM-Ti by Yunyang Xiong et al. (Meta AI), image encoder (24.8 MB) and point
  decoder (16.6 MB), the authors' ONNX export: https://github.com/yformer/EfficientSAM (Apache-2.0),
  files from https://huggingface.co/yunyangx/EfficientSAM (Apache-2.0, revision 1cf49585)
- ONNX Runtime Java API and JNI bridge 1.28.0 by Microsoft (MIT), from Maven Central
  (com.microsoft.onnxruntime:onnxruntime-android). The runtime library itself is the one sherpa-onnx ships (1.28.2).

## Faces and eyes (Censor Blur, Censor Bar, assets/faces)

BlazeFace (short range) by Google (MediaPipe), Apache License 2.0, 213 KB, run on the phone with ONNX Runtime. No ML Kit, no
Google service, nothing is downloaded or sent.
- Model page and card: https://huggingface.co/litert-community/MediaPipe-FaceDetector-BlazeFace-Short-Range (revision 1ab2d032),
  paper: https://arxiv.org/abs/1907.05047. The card says the pictures it learned from were taken with consent.
- Changed for Bombocut: the file is rewritten from TensorFlow Lite to ONNX, the same layers and weights
  (`android/tools/blazeface.py`, both files are checked by SHA-256). The result is small, so it is in git.
- The license text ships in the app next to the model: `assets/faces/LICENSE.txt`.

## Caption translation (Translate)

- bergamot-translator by Mozilla and the Bergamot project (WebAssembly build, the same files as the iPhone app,
  Bombocut/Resources/Bergamot), MPL-2.0: https://github.com/mozilla/bergamot-translator
- Translation models: Firefox Translations models by Mozilla, downloaded on request from Mozilla's model service
  (firefox.settings.services.mozilla.com), MPL-2.0: https://github.com/mozilla/firefox-translations-models
