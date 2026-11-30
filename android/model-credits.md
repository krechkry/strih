Speech model used by Bombocut for Android to make captions on the phone (files unchanged from the source below).

- Parakeet TDT 0.6B v3 by NVIDIA, CC BY 4.0: https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3
- Parakeet Ultra by Moondream (re-training of the model above), CC BY 4.0: https://huggingface.co/moondream/parakeet-ultra
- sherpa-onnx int8 conversion by tpmaerk, CC BY 4.0: https://huggingface.co/tpmaerk/parakeet-ultra-sherpa-onnx-int8

License: Creative Commons Attribution 4.0, https://creativecommons.org/licenses/by/4.0/

## Czech word list (captions spelling, app/src/main/assets/cs-words.txt.gz)

49,756 Czech words used to turn Polish and Slovak spellings in captions into Czech ones: words seen at least 200 times
in Hermit Dave's FrequencyWords (2018 Czech list, built from OpenSubtitles 2018), Czech letters only.
- FrequencyWords by Hermit Dave: https://github.com/hermitdave/FrequencyWords (content CC BY-SA 4.0)
- Source corpus: OpenSubtitles 2018, http://opus.nlpl.eu/OpenSubtitles2018.php
License: Creative Commons Attribution-ShareAlike 4.0, https://creativecommons.org/licenses/by-sa/4.0/

## Remove noise (Speech, app assets denoise/dpdfnet2_48khz_hr.onnx)

Noise removal for speech, run on the phone through sherpa-onnx (file unchanged from the source below).
- DPDFNet by Ceva (dual-path DeepFilterNet), Apache 2.0: https://github.com/ceva-ip/DPDFNet
- ONNX export published by sherpa-onnx (k2-fsa), Apache 2.0: https://github.com/k2-fsa/sherpa-onnx/releases/tag/speech-enhancement-models
License: Apache License 2.0, https://www.apache.org/licenses/LICENSE-2.0

## Auto Mix's sound classifier (app assets tagging/model.int8.onnx, tagging/labels.csv)

Hears where a sound has speech or music, on the phone, through sherpa-onnx (files unchanged from the source below).
- CED (Consistent Ensemble Distillation) tiny by Xiaomi (Heinrich Dinkel et al.), trained on AudioSet, Apache 2.0: https://github.com/RicherMans/CED
- int8 ONNX conversion published by sherpa-onnx (k2-fsa), Apache 2.0: https://github.com/k2-fsa/sherpa-onnx/releases/tag/audio-tagging-models
- Labels: AudioSet ontology by Google, CC BY 4.0: https://research.google.com/audioset/
License: Apache License 2.0, https://www.apache.org/licenses/LICENSE-2.0
