# R8 makes the release build small (docs/google-play.md, Zmenseni kodu). Only what C++ code looks up by name is kept:
# R8 can't see that. Everything else (saved projects through kotlinx.serialization, Media3, Play Billing, Compose) needs
# nothing here, the libraries bring their own rules. Keep it narrow: Google Play measures how much R8 may touch, and a
# rule like "-keep class cz.krechler.** { *; }" would undo all of it.
# Native methods and the names of the types they take are kept by Android's own rules (proguard-android-optimize.txt).

# sherpa-onnx (captions, Remove noise): C++ reads the settings field by field, each with its type, also the ones of
# models we don't use
-keepclassmembers,includedescriptorclasses class com.k2fsa.sherpa.onnx.Offline*Config, com.k2fsa.sherpa.onnx.FeatureConfig, com.k2fsa.sherpa.onnx.HomophoneReplacerConfig, com.k2fsa.sherpa.onnx.QnnConfig {
    !static <fields>;
}
# and makes the results itself
-keep class com.k2fsa.sherpa.onnx.OfflineRecognizerResult, com.k2fsa.sherpa.onnx.DenoisedAudio {
    <init>(...);
}

# ONNX Runtime (masks, faces): C++ makes what a model gives back, what it says about itself, and its errors
-keep,includedescriptorclasses class ai.onnxruntime.OnnxTensor, ai.onnxruntime.OnnxSparseTensor, ai.onnxruntime.OnnxSequence, ai.onnxruntime.OnnxMap, ai.onnxruntime.OnnxModelMetadata, ai.onnxruntime.NodeInfo, ai.onnxruntime.TensorInfo, ai.onnxruntime.SequenceInfo, ai.onnxruntime.MapInfo, ai.onnxruntime.OrtException {
    <init>(...);
}
-keepnames class ai.onnxruntime.OnnxValue
# A tensor made from a picture doesn't copy it: C++ reads the memory of this buffer while the model runs. Nobody reads the
# field, so R8 threw it away, the memory was freed in the middle and masks came out different every time, or empty
-keepclassmembers class ai.onnxruntime.OnnxTensor {
    java.nio.Buffer buffer;
}
