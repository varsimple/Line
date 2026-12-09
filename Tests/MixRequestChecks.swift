import Foundation
@main struct Checks {
    static func main() {
        for seed in [nil, "-10_42"] as [String?] {
            for libraryOnly in [false, true] {
                for batch in 0..<20 {
                    let params = VKMixRequest.parameters(seed: seed, continuing: batch > 0, libraryOnly: libraryOnly)
                    precondition(params["append"] == (batch == 0 ? "0" : "1"), "append must never become a page number")
                    precondition(params["entity_id"] == seed, "seed must survive every continuation")
                    precondition(params["mix_id"] == (seed != nil ? "track_mix" : libraryOnly ? "my_music" : "common"))
                }
            }
        }
        print("Mix request checks passed: 20 batches per mode, boolean continuation and preserved seed")
    }
}
