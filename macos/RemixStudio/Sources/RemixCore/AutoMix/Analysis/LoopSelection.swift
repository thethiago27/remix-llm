import Foundation

public func chooseLoopMode(
    role: LoopRole,
    creativity: CreativityLevel,
    percMean: Double,
    vocMean: Double,
    lowDBMean: Double,
    transitionBeats: Int
) -> LoopMode {
    if role == .loopIn {
        if creativity == .subtle { return .repeat }
        if creativity == .festival {
            if percMean >= 0.52 && transitionBeats >= 16 { return .rollHalving }
            if lowDBMean >= -9.5 { return .rampHPF }
            return .repeat
        }
        return (lowDBMean >= -9.0 && transitionBeats >= 16) ? .rampHPF : .repeat
    }
    if creativity == .subtle {
        return (lowDBMean >= -8.0 && transitionBeats >= 16) ? .rampHPF : .repeat
    }
    if creativity == .festival {
        if percMean >= 0.42 && transitionBeats >= 8 { return .rollHalving }
        if vocMean >= 0.14 { return .echoFade }
        return .rampHPF
    }
    if lowDBMean >= -9.5 || percMean < 0.45 { return .rampHPF }
    if percMean >= 0.55 && transitionBeats >= 16 { return .rollHalving }
    if vocMean >= 0.14 { return .echoFade }
    return .repeat
}

private func sliceMean(_ values: [Float], _ lo: Int, _ hi: Int) -> Double {
    let a = max(0, lo)
    let b = min(values.count, hi)
    guard b > a else { return 0.0 }
    var s = 0.0
    for i in a..<b { s += Double(values[i]) }
    return s / Double(b - a)
}

public func findBestLoopOut(
    track: AutoMixTrackAnalysis,
    cueOut: Int,
    transitionBeats: Int,
    creativity: CreativityLevel = .club
) -> LoopSpec? {
    let startTr = max(0, cueOut - transitionBeats)
    let bpb = max(1, track.grid.beatsPerBar)
    // um loop da introdução no lugar de um drop derruba a transição inteira
    func temForca(_ inicio: Int, _ batidas: Int) -> Bool {
        RegrasDeSom.quedaDoLoop(inicio: inicio, batidas: batidas, cueOut: cueOut, janela: transitionBeats, perfil: track.profile) <= RegrasDeSom.quedaMaximaDoLoopDB
    }
    var bestCand: LoopCandidate?
    var bestScore = -1e9
    for lc in track.loopCandidates where lc.kind == .instrumentalGroove {
        if lc.startBeat + lc.lengthBeats > cueOut || lc.vocalMean >= 0.32 { continue }
        if lc.startBeat < startTr - RegrasDeSom.alcanceDoLoop || !temForca(lc.startBeat, lc.lengthBeats) { continue }
        let vbc = vocalBoundaryCleanliness(track.profile, startBeat: lc.startBeat, lengthBeats: lc.lengthBeats)
        if vbc < 0.35 { continue }
        let dist = Double(abs(lc.startBeat - startTr))
        let prox = max(0.0, 1.0 - dist / max(32.0, Double(track.profile.count) * 0.5))
        let vbcBonus = vbc >= 0.55 ? 0.25 * vbc : -0.30 * (0.55 - vbc)
        var sc = lc.score + 0.25 * prox - 0.35 * lc.vocalMean + vbcBonus
        if let dm = track.instrumentMean("drum", from: lc.startBeat, to: lc.startBeat + lc.lengthBeats) {
            sc += 0.20 * dm
        }
        if sc > bestScore { bestScore = sc; bestCand = lc }
    }
    if let best = bestCand {
        let percM = sliceMean(track.profile.percussiveRatio, best.startBeat, best.startBeat + best.lengthBeats)
        let lowM = sliceMean(track.profile.lowDB, best.startBeat, best.startBeat + best.lengthBeats)
        let mode = chooseLoopMode(role: .loopOut, creativity: creativity, percMean: percM, vocMean: best.vocalMean, lowDBMean: lowM, transitionBeats: transitionBeats)
        let reps = max(2, Int(ceil(Double(transitionBeats) / Double(max(1, best.lengthBeats)))))
        return try? LoopSpec(atBeat: Double(best.startBeat), lengthBeats: Double(best.lengthBeats), repeats: reps, mode: mode, role: .loopOut)
    }

    let n = track.profile.count
    let loopLen = transitionBeats >= bpb * 4 ? bpb * 2 : bpb
    let loSearch = max(track.grid.downbeatPhase, startTr - bpb * 4)
    let hiSearch = max(loSearch, min(cueOut - loopLen, n - loopLen))
    var bestB: Int?
    var bestCost = 1e9
    for b in stride(from: track.grid.snapToBar(Double(loSearch), direction: .ceil), through: hiSearch, by: bpb) where temForca(b, loopLen) {
        let v = sliceMean(track.profile.vocalActivity, b, b + loopLen)
        let p = sliceMean(track.profile.percussiveRatio, b, b + loopLen)
        let vbc = vocalBoundaryCleanliness(track.profile, startBeat: b, lengthBeats: loopLen)
        var cost = v - 0.25 * p - (vbc >= 0.55 ? 0.45 * vbc : 0.15 * vbc)
        if let dm = track.instrumentMean("drum", from: b, to: b + loopLen) { cost -= 0.20 * dm }
        if cost < bestCost { bestCost = cost; bestB = b }
    }
    guard let bb = bestB else { return nil }
    let mode = chooseLoopMode(
        role: .loopOut,
        creativity: creativity,
        percMean: sliceMean(track.profile.percussiveRatio, bb, bb + loopLen),
        vocMean: sliceMean(track.profile.vocalActivity, bb, bb + loopLen),
        lowDBMean: sliceMean(track.profile.lowDB, bb, bb + loopLen),
        transitionBeats: transitionBeats
    )
    let reps = max(2, Int(ceil(Double(transitionBeats) / Double(max(1, loopLen)))))
    return try? LoopSpec(atBeat: Double(bb), lengthBeats: Double(loopLen), repeats: reps, mode: mode, role: .loopOut)
}

public func findBestLoopIn(
    track: AutoMixTrackAnalysis,
    cueIn: Int,
    transitionBeats: Int,
    creativity: CreativityLevel = .club
) -> LoopSpec? {
    let bpb = max(1, track.grid.beatsPerBar)
    if transitionBeats < bpb * 3 { return nil }
    let n = track.profile.count
    var loopLen = bpb
    if transitionBeats >= bpb * 8 && cueIn + bpb * 2 <= n &&
        vocalBoundaryCleanliness(track.profile, startBeat: cueIn, lengthBeats: bpb * 2) >= 0.55 {
        loopLen = bpb * 2
    }
    let endB = min(n, cueIn + loopLen)
    guard endB - cueIn >= loopLen else { return nil }

    let eNorm = track.profile.energyNormalized()
    let eWin = sliceMean(eNorm, cueIn, endB)
    let percWin = sliceMean(track.profile.percussiveRatio, cueIn, endB)
    let vocWin = sliceMean(track.profile.vocalActivity, cueIn, endB)
    let lowWin = sliceMean(track.profile.lowDB, cueIn, endB)
    let vbc = vocalBoundaryCleanliness(track.profile, startBeat: cueIn, lengthBeats: loopLen)

    let cleanCandNear = track.loopCandidates.contains { lc in
        abs(lc.startBeat - cueIn) <= bpb &&
        (lc.kind == .instrumentalGroove || lc.kind == .buildupGroove) &&
        lc.vocalMean < 0.35 &&
        vocalBoundaryCleanliness(track.profile, startBeat: lc.startBeat, lengthBeats: lc.lengthBeats) >= 0.55
    }
    guard (eWin >= 0.10 && percWin >= 0.18 && vbc >= 0.45) || cleanCandNear else { return nil }
    if let dm = track.instrumentMean("drum", from: cueIn, to: endB), dm < 0.20 { return nil }

    let mode = chooseLoopMode(role: .loopIn, creativity: creativity, percMean: percWin, vocMean: vocWin, lowDBMean: lowWin, transitionBeats: transitionBeats)
    let reps = (creativity == .festival && transitionBeats >= 24 && loopLen * 3 <= transitionBeats - 4) ? 3 : 2
    return try? LoopSpec(atBeat: Double(cueIn), lengthBeats: Double(loopLen), repeats: reps, mode: mode, role: .loopIn)
}
