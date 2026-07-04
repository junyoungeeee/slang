import Foundation
import CoreGraphics
import simd

/// 치즈슬랑 물리 시뮬레이션.
///
/// 치즈 이미지를 (cols+1)×(rows+1) 격자 메시로 다루고, 각 격자점을 스프링-질점으로
/// 시뮬레이션한다. 핵심 물성은 소성(plasticity): 크게 늘린 뒤 손을 떼면 아주 약간만
/// 탄성 복귀하고, 늘어난 모양이 대부분 유지된 채 오랜 시간에 걸쳐 천천히 원래 모양으로
/// 돌아간다. (진짜 치즈슬랑처럼)
///
/// 좌표는 전부 치즈 스프라이트의 단위 좌표계(0...1, 좌하단 원점).
/// 범위를 벗어나면 원래 크기 밖으로 늘어난 것이다.
final class CheeseSimulation {

    // MARK: - Mesh

    let cols = 12
    let rows = 12
    var nx: Int { cols + 1 }
    var vertexCount: Int { (cols + 1) * (rows + 1) }

    private(set) var home: [SIMD2<Float>] = []   // 원래 모양
    private(set) var rest: [SIMD2<Float>] = []   // 소성 변형이 반영된 "현재의 쉬는 모양"
    private(set) var pos: [SIMD2<Float>] = []    // 현재 위치
    private var vel: [SIMD2<Float>] = []

    // MARK: - Tuning (단위 좌표계 기준)

    private let grabRadius: Float = 0.30        // 손가락 영향 반경
    private let maxStretch: Float = 1.15        // 한 번에 늘릴 수 있는 최대 변위 (tanh 소프트캡)
    private let grabbedStiffness: Float = 260   // 잡혀 있을 때: 손가락을 살짝 늦게 따라오는 쫀득함
    private let grabbedDamping: Float = 22
    private let freeStiffness: Float = 85       // 놓았을 때: 낮은 감쇠로 탱글탱글 흔들림
    private let freeDamping: Float = 5.5
    private let smoothing: Float = 7            // 이웃 정점과의 편차 스무딩 (접힘 방지)
    private let creepRate: Float = 0.09         // 늘어난 모양이 원래대로 흘러 돌아가는 속도 (~25초)
    private let maxRetention: Float = 0.87      // 크게 늘렸을 때 유지되는 변형 비율 (13%만 되튐)

    // MARK: - State

    private struct Grab {
        var startUnit: SIMD2<Float>
        var currentUnit: SIMD2<Float>
        var weights: [Float]
        var soundedPull: Float = 0
        var hasPlayed = false
    }
    private var grabs: [AnyHashable: Grab] = [:]
    private(set) var isSettled = false

    /// 그림자 연출용: 현재 가로로 퍼진 정도 (1 = 원래 폭)
    var horizontalSpread: Float {
        var minX: Float = .greatestFiniteMagnitude
        var maxX: Float = -.greatestFiniteMagnitude
        for p in pos {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
        }
        return max(0.5, maxX - minX)
    }

    init() {
        for y in 0...rows {
            for x in 0...cols {
                home.append(SIMD2(Float(x) / Float(cols), Float(y) / Float(rows)))
            }
        }
        rest = home
        pos = home
        vel = Array(repeating: .zero, count: home.count)
    }

    // MARK: - Grab lifecycle

    func beginGrab(key: AnyHashable, at unit: SIMD2<Float>) {
        // 현재 (변형된) 정점 위치 기준으로 가중치 계산 → 이미 늘어난 부분도 잡을 수 있다
        var weights = [Float](repeating: 0, count: vertexCount)
        var nearest: Float = .greatestFiniteMagnitude
        for i in 0..<vertexCount {
            let d = simd_length(pos[i] - unit)
            nearest = min(nearest, d)
            let t = d / grabRadius
            weights[i] = expf(-t * t * 2.2)
        }
        guard nearest < 0.16 else { return }   // 치즈에서 먼 빈 곳 터치는 무시

        // 잡는 순간 손가락 쪽으로 살짝 눌리는 딤플
        for i in 0..<vertexCount where weights[i] > 0.02 {
            vel[i] += (unit - pos[i]) * weights[i] * 2.6
        }

        grabs[key] = Grab(startUnit: unit, currentUnit: unit, weights: weights)
        isSettled = false
        Haptics.grab()
    }

    func moveGrab(key: AnyHashable, to unit: SIMD2<Float>) {
        guard var grab = grabs[key] else { return }
        grab.currentUnit = unit

        // 늘어나는 정도에 따라 사운드/햅틱: 처음 늘리기 시작할 때 한 번,
        // 이후 일정 거리 더 늘어날 때마다 두 사운드가 번갈아 재생된다.
        let pull = simd_length(softCap(grab.currentUnit - grab.startUnit))
        if pull < grab.soundedPull - 0.15 {
            grab.soundedPull = pull   // 다시 밀어넣었다 늘리면 또 소리가 나도록
        }
        if (!grab.hasPlayed && pull > 0.05) || pull > grab.soundedPull + 0.24 {
            grab.hasPlayed = true
            grab.soundedPull = pull
            SoundManager.shared.playStretch(intensity: pull / maxStretch)
            Haptics.stretch(CGFloat(pull / maxStretch))
        }

        grabs[key] = grab
    }

    func endGrab(key: AnyHashable) {
        guard let grab = grabs.removeValue(forKey: key) else { return }
        let d = softCap(grab.currentUnit - grab.startUnit)
        let pull = simd_length(d)

        // 소성 변형: 살짝 눌렀으면 거의 다 되돌아오고(탄성),
        // 크게 늘렸으면 대부분 유지되고 아주 약간만 되튄다.
        let retention = maxRetention * smoothstep(0.04, 0.35, pull)
        if retention > 0 {
            for i in 0..<vertexCount {
                rest[i] += grab.weights[i] * d * retention
            }
        }
        if pull > 0.03 { Haptics.release() }
    }

    /// 흔들리며 원래 모양으로 복귀
    func reset() {
        rest = home
        grabs.removeAll()
        isSettled = false
        Haptics.release()
        SoundManager.shared.playStretch(intensity: 0.7)
    }

    // MARK: - Simulation step

    func step(dt: Float) {
        guard dt > 0, !isSettled || !grabs.isEmpty else { return }

        // 1. 각 정점의 목표 위치 = 쉬는 모양 + 모든 손가락의 당김(가중치 적용)
        var target = rest
        var grabWeight = [Float](repeating: 0, count: vertexCount)
        for grab in grabs.values {
            let d = softCap(grab.currentUnit - grab.startUnit)
            for i in 0..<vertexCount {
                target[i] += grab.weights[i] * d
                grabWeight[i] = max(grabWeight[i], grab.weights[i])
            }
        }

        // 2. 스프링 적분 — 잡힌 곳은 빳빳하게 따라오고, 자유로운 곳은 탱글탱글 흔들린다
        for i in 0..<vertexCount {
            let g = grabWeight[i]
            let k = freeStiffness + (grabbedStiffness - freeStiffness) * g
            let damping = freeDamping + (grabbedDamping - freeDamping) * g
            vel[i] += (target[i] - pos[i]) * k * dt
            vel[i] *= expf(-damping * dt)
            pos[i] += vel[i] * dt
        }

        // 3. 이웃 스무딩 — 표면이 접히거나 찢겨 보이지 않게 편차를 부드럽게 편다
        let blend = min(1, smoothing * dt)
        var dev = [SIMD2<Float>](repeating: .zero, count: vertexCount)
        for i in 0..<vertexCount { dev[i] = pos[i] - target[i] }
        for y in 1..<rows {
            for x in 1..<cols {
                let i = y * nx + x
                let avg = (dev[i - 1] + dev[i + 1] + dev[i - nx] + dev[i + nx]) * 0.25
                pos[i] += (avg - dev[i]) * blend * (1 - grabWeight[i])
            }
        }

        // 4. 크리프 — 늘어난 쉬는 모양이 아주 천천히 원래 모양으로 흘러 돌아간다
        let creep = 1 - expf(-creepRate * dt)
        for i in 0..<vertexCount {
            rest[i] += (home[i] - rest[i]) * creep * (1 - grabWeight[i])
        }

        // 5. 완전히 잠잠해지면 시뮬레이션을 쉬게 한다 (배터리)
        if grabs.isEmpty {
            var maxDev: Float = 0
            for i in 0..<vertexCount {
                maxDev = max(maxDev, simd_length_squared(pos[i] - home[i]))
                maxDev = max(maxDev, simd_length_squared(vel[i]) * 0.01)
            }
            if maxDev < 1e-7 {
                pos = home
                rest = home
                vel = Array(repeating: .zero, count: vertexCount)
                isSettled = true
            }
        }
    }

    // MARK: - Helpers

    /// 큰 변위일수록 저항이 커지는 소프트캡 (쭉 늘어나다 팽팽해지는 느낌)
    private func softCap(_ d: SIMD2<Float>) -> SIMD2<Float> {
        let len = simd_length(d)
        guard len > 1e-5 else { return d }
        return d * (maxStretch * tanhf(len / maxStretch) / len)
    }

    private func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = simd_clamp((x - e0) / (e1 - e0), 0, 1)
        return t * t * (3 - 2 * t)
    }

    #if DEBUG
    // 시뮬레이터 검증용 자동 데모: `-autoStretch` 런치 인자를 주면
    // 1초 뒤 오른쪽 면을 잡아 2초간 늘렸다가 놓는다. (터치 주입이 불가능한 환경용)
    private lazy var autoStretchEnabled = ProcessInfo.processInfo.arguments.contains("-autoStretch")
    private var demoStartTime: TimeInterval = 0
    private var demoPhase = 0

    func runAutoStretchDemoIfNeeded(now: TimeInterval) {
        guard autoStretchEnabled else { return }
        if demoStartTime == 0 { demoStartTime = now }
        let t = now - demoStartTime
        let start = SIMD2<Float>(0.88, 0.55)

        switch demoPhase {
        case 0 where t >= 1.0:
            beginGrab(key: "demo", at: start)
            demoPhase = 1
        case 1:
            let progress = Float(min(1, (t - 1.0) / 2.0))
            moveGrab(key: "demo", to: start + SIMD2(1.0, 0.35) * progress)
            if progress >= 1 {
                endGrab(key: "demo")
                demoPhase = 2
            }
        default:
            break
        }
    }
    #endif
}
