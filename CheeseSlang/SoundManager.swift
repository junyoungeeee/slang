import AVFoundation

/// 늘리기 사운드 재생.
///
/// 번들에 있는 `squish1.mp3`, `squish2.mp3` 중 하나를 랜덤으로 재생한다.
/// 사운드를 바꾸려면 CheeseSlang/Resources/의 mp3 파일을 교체하면 되고,
/// 파일을 더 추가하려면 아래 `soundNames`에 이름만 넣으면 랜덤 후보에 포함된다.
final class SoundManager {
    static let shared = SoundManager()

    private let soundNames = ["squish1", "squish2"]
    private var pools: [[AVAudioPlayer]] = []   // 사운드별로 플레이어 몇 개씩 두어 겹쳐 재생 가능

    private init() {
        // .playback: 무음 스위치가 켜져 있어도 소리가 난다 (.ambient는 무음 모드에서 묵음됨)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)

        for name in soundNames {
            guard let url = Bundle.main.url(forResource: name, withExtension: "mp3") else { continue }
            var pool: [AVAudioPlayer] = []
            for _ in 0..<3 {
                if let player = try? AVAudioPlayer(contentsOf: url) {
                    player.prepareToPlay()
                    pool.append(player)
                }
            }
            if !pool.isEmpty { pools.append(pool) }
        }
    }

    /// 사용자가 늘릴 때 호출 — 사운드 중 하나가 랜덤으로 나온다.
    /// - Parameter intensity: 0...1, 늘린 정도. 클수록 소리가 커진다.
    func playStretch(intensity: Float = 1) {
        guard let pool = pools.randomElement() else { return }
        guard let player = pool.first(where: { !$0.isPlaying }) ?? pool.first else { return }
        player.currentTime = 0
        player.volume = 0.5 + 0.5 * min(1, max(0, intensity))
        player.play()
    }
}
