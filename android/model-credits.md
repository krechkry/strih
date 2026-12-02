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
