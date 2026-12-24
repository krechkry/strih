import AppKit
@testable import Bombocut

/// The authors of what the app is made of, in the window "About Bombocut". The same list as on the iPhone (AboutView), and
/// what only the Mac has.
@MainActor
enum Credits {
    private static let ccby = "CC BY 4.0", ccbyURL = "https://creativecommons.org/licenses/by/4.0/"
    private struct Part { var name: String, text: String, links: [String] = [] }

    private static var parts: [Part] {
        [Part(name: "Parakeet TDT 0.6B v3", text: "NVIDIA. Speech recognition model. License: CC BY 4.0."),
         Part(name: "Parakeet Ultra", text: "Moondream. Further training of Parakeet TDT v3, converted to Core ML by FluidInference. License: CC BY 4.0."),
         Part(name: "speaker-diarization-community-1", text: """
         pyannote. Hears who speaks when. With the voice model of WeSpeaker (voxceleb-resnet34-LM) and the PLDA parameters of Brno University of Technology, \
         BUT Speech@FIT. Downloaded on its own, as modified Core ML conversions made by Fluid Inference. License: CC BY 4.0.
         Plaquet and Bredin: Powerset multi-class cross entropy loss for neural speaker diarization, Interspeech 2023. \
         Wang et al.: WeSpeaker, a research and production oriented speaker embedding learning toolkit, ICASSP 2023. \
         Landini et al.: Bayesian HMM clustering of x-vector sequences (VBx) in speaker diarization, Computer Speech and Language, 2022.
         """, links: ["https://huggingface.co/pyannote/speaker-diarization-community-1", "https://github.com/wenet-e2e/wespeaker", "https://huggingface.co/FluidInference/speaker-diarization-coreml"]),
         Part(name: "FluidAudio", text: "FluidInference. Runs the speech and voice models. License: Apache 2.0. Contains VBx (Brno University of Technology, Apache 2.0) and fastcluster, see below."),
         Part(name: "DeepFilterNet3", text: "Hendrik Schröter. Noise removal for speech, converted to Core ML by aufklarer. License: MIT / Apache 2.0."),
         Part(name: "speech-swift", text: "soniqo. Signal processing around DeepFilterNet3. License: Apache 2.0."),
         Part(name: "Beat This!", text: "CPJKU, JKU Linz. Finds the beats and bar lines of songs. License: MIT."),
         Part(name: "Firefox Translations, bergamot-translator", text: "Mozilla and the Bergamot project. Caption translation. License: MPL 2.0."),
         Part(name: "Google Fonts", text: "The fonts for texts and captions, by their designers. License: SIL Open Font License 1.1 (Luckiest Guy and Ultra: Apache 2.0)."),
         Part(name: "Spectral Film LUT", text: "The looks for log footage were made with it. License: MIT."),
         Part(name: "ZIPFoundation", text: "Thomas Zoechling. Packs projects into .bbc files. License: MIT."),
         Part(name: "fastcluster", text: fastcluster)]
    }

    private static let fastcluster = """
    Copyright: until package version 1.1.23: © 2011 Daniel Müllner <https://danifold.net>. All changes from version 1.1.24 on: © Google Inc. <https://www.google.com>. All rights reserved.
    Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met: \
    Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer. \
    Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
    THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF \
    MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, \
    EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED \
    AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED \
    OF THE POSSIBILITY OF SUCH DAMAGE.
    """

    static var text: NSAttributedString {
        let out = NSMutableAttributedString(), soft = NSFont.systemFont(ofSize: 10.5), para = NSMutableParagraphStyle()
        para.paragraphSpacing = 3
        func add(_ s: String, _ f: NSFont, _ c: NSColor = .labelColor, link: String? = nil) {
            var a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: c, .paragraphStyle: para]
            if let link, let u = URL(string: link) { a[.link] = u }
            out.append(NSAttributedString(string: s, attributes: a))
        }
        for p in parts {
            add(p.name + "\n", .systemFont(ofSize: 11, weight: .semibold))
            add(p.text + "\n", soft, .secondaryLabelColor)
            for l in p.links { add(l.replacingOccurrences(of: "https://", with: "") + "\n", soft, .linkColor, link: l) }
            if p.text.contains(ccby) { add(ccby + "\n", soft, .linkColor, link: ccbyURL) }
            add("\n", .systemFont(ofSize: 5))
        }
        return out
    }

    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: text])
        NSApp.activate()
    }
}
