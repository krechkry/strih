import Foundation
@testable import Bombocut

/// An error in words for the window. The core shared with the iPhone speaks of an iPhone, and the commands shared with
/// Claude speak English.
func inWords(_ e: Error) -> String {
    guard let own = (e as? EditError)?.text else {
        return [("iPhonem", "Macem"), ("iPhonu", "Macu"), ("iPhone", "Mac")].reduce(e.localizedDescription) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
    let known: [(String, String)] = [
        ("shorter than 0.1 s", L("That would leave less than a tenth of a second. Delete the clip instead.", "Zbyla by míň než desetina vteřiny. Radši klip smaž.")),
        ("at least 0.1 s long", L("The piece has to be at least a tenth of a second long.", "Kousek musí mít aspoň desetinu vteřiny.")),
        ("the footage runs from 0", L("There is no more footage there.", "Dál už záběr nemá.")),
        ("a split has to be inside", L("There is a cut here already. Move the playhead a little.", "Tady už střih je. Posuň playhead o kousek dál.")),
        ("not on the timeline", L("It isn't in the video any more.", "Ve videu už to není.")),
        ("is not there any more", L("It isn't in the video any more.", "Ve videu už to není.")),
        ("locked by the person", L("This part is locked.", "Tahle část je zamčená.")),
        ("speed curve", L("This clip has a speed curve from the iPhone, it can't be cut or shortened here yet.", "Klip má rychlostní křivku z iPhonu, tady ho zatím nejde stříhat ani zkracovat.")),
        ("a picture has no speed", L("A photo has no speed.", "Fotka nemá rychlost.")),
        ("in a podcast with more cameras", Session.together),
        ("nothing to undo", L("There is nothing to take back.", "Není co vracet.")),
        ("nothing to do again", L("There is nothing to do again.", "Není co zopakovat.")),
        ("this step can't be read", L("This step can't be taken back any more.", "Tenhle krok už vrátit nejde.")),
        ("is already ", L("It is done already.", "Už je to hotové.")),
    ]
    return known.first { own.contains($0.0) }?.1 ?? own
}
