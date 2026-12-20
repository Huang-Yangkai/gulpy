import SpriteKit

final class PetScene: SKScene {
    private var petNode: PetNode?

    override init(size: CGSize) {
        super.init(size: size)
        backgroundColor = .clear
        scaleMode = .aspectFit
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMove(to view: SKView) {
        let pet = PetNode()
        pet.position = CGPoint(x: size.width / 2, y: size.height / 2)
        addChild(pet)
        petNode = pet
    }

    func updateMood(_ mood: PetState.Mood) {
        petNode?.setMood(mood)
    }

    func loadAtlas(from directory: URL) {
        try? petNode?.loadAnimations(from: directory)
    }
}
