import SpriteKit

final class PetNode: SKNode {
    private let spriteBody: SKSpriteNode
    private var defaultShape: SKShapeNode?
    private var animations: [String: SKAction] = [:]
    private var currentState: String = "idle"

    override init() {
        spriteBody = SKSpriteNode(color: .clear, size: CGSize(width: Constants.petSize, height: Constants.petSize))
        super.init()
        spriteBody.position = .zero
        addChild(spriteBody)
        useDefaultAppearance()
        startIdleAnimation()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func loadAnimations(from directory: URL) throws {
        let loaded = try PetAtlasLoader().loadAnimations(from: directory)
        animations = loaded
        defaultShape?.removeFromParent()
        defaultShape = nil
        spriteBody.isHidden = false
        play(state: "idle")
    }

    func useDefaultAppearance() {
        spriteBody.isHidden = true
        defaultShape?.removeFromParent()

        let shape = SKShapeNode(circleOfRadius: Constants.petSize / 2)
        shape.fillColor = .systemOrange
        shape.strokeColor = .systemOrange.withAlphaComponent(0.8)
        shape.lineWidth = 2
        addChild(shape)
        defaultShape = shape
    }

    func play(state: String) {
        guard currentState != state else { return }
        currentState = state
        spriteBody.removeAllActions()
        if let action = animations[state] {
            spriteBody.run(action, withKey: "animation")
        }
    }

    private func startIdleAnimation() {
        let scaleUp = SKAction.scale(to: 1.05, duration: Constants.idleAnimationDuration / 2)
        let scaleDown = SKAction.scale(to: 0.95, duration: Constants.idleAnimationDuration / 2)
        let sequence = SKAction.sequence([scaleUp, scaleDown])
        let repeatForever = SKAction.repeatForever(sequence)
        run(repeatForever, withKey: "idle")
    }

    func setMood(_ mood: PetState.Mood) {
        switch mood {
        case .happy:
            spriteBody.colorBlendFactor = 0
            defaultShape?.fillColor = .systemOrange
        case .sleepy:
            spriteBody.color = .systemIndigo
            spriteBody.colorBlendFactor = 0.3
            defaultShape?.fillColor = .systemIndigo
        case .hungry:
            spriteBody.color = .systemRed
            spriteBody.colorBlendFactor = 0.3
            defaultShape?.fillColor = .systemRed.withAlphaComponent(0.7)
        case .bored, .sick:
            break
        }
    }
}
