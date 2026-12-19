import AVFoundation
import AVKit
import MediaPlayer
import Combine
import UIKit

@MainActor
extension PlaybackCoordinator {
    // MARK: Controls

    func togglePause() {
        guard !isExitingOrTornDown else { return }
        // Interrupted: playback is already stopped whatever the button shows, so this tap means ▶.
        let failed = current.flatMap { errors[$0] } != nil
        setPaused(failed || interrupted || (readyIndex != nil && engine.isPaused && !engine.isWaiting) ? false : wantsPlayback)
    }

    func setPaused(_ value: Bool) {
        guard !isExitingOrTornDown else { return }
        pausedByBackground = false
        let wasInterrupted = interrupted
        if !value {
            if interrupted { interrupted = false }
            if wasInterrupted { recoverInterruptedTransport = true; audioSessionActive = false }
        } else { recoverInterruptedTransport = false }
        let requested = !value
        if wantsPlayback != requested { wantsPlayback = requested }
        if transportPaused != value { transportPaused = value }
        if value {
            pipRestoreGraceUntil = .distantPast
            continuePiP = false
        }
        if value {
            engine.pause()
            setPrefetchPaused(true)
            save(force: true)
        } else if readyIndex != nil {
            startTimer()
            // An explicit play wins over a stale interruption: iOS does not promise an `.ended` (another app's
            // audio, PiP interrupted by another app), and waiting for it left ▶ dead until the player was reopened.
            if duration > 0, engine.currentTime >= duration - 0.15, engine.kind == .avplayer { seek(fraction: 0) }
            play()
        } else if let current, errors[current] != nil {
            startTimer()
            retry(current)
        }
        publishNowPlaying()
    }

    func play() {
        guard !isExitingOrTornDown else { return }
        startTimer()
        setPrefetchPaused(false)
        activateAudioSession()
        let rate = effectiveRate
        let recover = recoverInterruptedTransport
        recoverInterruptedTransport = false
        engine.play(rate: rate)
    }

    func bindTransportRequests(_ target: PlayerEngine) {
        target.onPlaybackRequested = { [weak self, weak target] playing in
            guard let self, !self.isExitingOrTornDown, let target, self.engine === target, !self.restoringPiP else { return }
            if !playing, Date() < self.pipRestoreGraceUntil {
                self.resumeIfRequested()
                return
            }
            guard self.readyIndex != nil else {
                // nothing of the current episode is open yet: what the core holds is the one before
                if playing { target.pause() }
                return
            }
            self.setPaused(!playing)
        }
    }

    func resumeIfRequested() {
        guard !isExitingOrTornDown else { return }
        guard wantsPlayback, !interrupted, readyIndex != nil, engine.isPaused else { return }
        play()
    }

    func setMuted(_ on: Bool) {
        if muted != on { muted = on }
        engine.muted = on
    }

    func bindSRStats(_ target: PlayerEngine) {
        target.onSRStatsChange = { [weak self, weak target] stats in
            guard let self, !self.isExitingOrTornDown, let target, self.engine === target, self.srStats != stats else { return }
            self.srStats = stats
            self.showSRHandoffNoticeIfReady()
        }
    }

    func showSRHandoffNoticeIfReady() {
        guard pendingSRNotice == activation, engine.kind == .mpv, srConfig.preset.requiresMPV,
              engine.superResolutionStats.isActiveOnCurrentFrame else { return }
        pendingSRNotice = nil
        if notice != "已切至 MPV 开启实时超分" { notice = "已切至 MPV 开启实时超分" }
    }

    private func persistSRConfig(debounced: Bool) {
        srSaveTask?.cancel()
        srSaveTask = nil
        guard debounced else {
            VideoSRSettings.shared.config = srConfig
            return
        }
        srSaveTask = Task { [srConfig] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            VideoSRSettings.shared.config = srConfig
        }
    }

    func updateSuperResolution(_ next: VideoSRConfig) {
        guard srConfig != next else { return }
        var slidersOnly = srConfig
        slidersOnly.splitPosition = next.splitPosition
        slidersOnly.sharpenStrength = next.sharpenStrength
        srConfig = next
        if next.preset == .off { pendingSRNotice = nil }
        persistSRConfig(debounced: slidersOnly == next)
        if suppliedEngine == nil, engine.kind == .avplayer, !PlayerEngineSettings.isLocked(),
           !pipActive, !continuePiP, !backgrounded, next.preset.requiresMPV,
           let i = current, readyIndex == i, let src = openedSource ?? prepared[i],
           !(attempts[i]?.engines.contains(.mpv) ?? false), mpv?.supports(src) == true {
            let pos = max(0, seekHold?.target ?? engine.currentTime)
            if !isLive { carryPosition = (i, pos) }
            activate(i, announcingSRHandoff: true)
            return
        }
        engine.applySuperResolution(next)
        let stats = engine.superResolutionStats
        if srStats != stats { srStats = stats }
    }

    func setSplitComparePosition(_ pos: Double) {
        guard pos.isFinite else { return }
        let range = VideoSRConfig.splitRange
        let clamped = min(range.upperBound, max(range.lowerBound, pos))
        guard srConfig.splitPosition != clamped else { return }
        srConfig.splitPosition = clamped
        persistSRConfig(debounced: true)
        engine.updateSplitComparePosition(clamped)
    }

    /// ±10 s buttons / double tap.
    func seek(by seconds: Double) {
        guard duration > 0 else { return }
        let base = seekHold?.target ?? engine.currentTime
        let t = max(0, min(duration - 0.5, base + seconds))
        seek(fraction: t / duration)
    }

    func refreshMediaOptions() {
        let a = engine.audioTracks, st = engine.subtitleTracks
        if a != audioOptions { audioOptions = a }
        let all = st + externalSubtitles.tracks
        if all != subtitleOptions { subtitleOptions = all }
        let audio = engine.selectedAudio
        if audio != audioSelected { audioSelected = audio }
        let sel = externalSubtitles.selected ?? engine.selectedSubtitle
        if sel != subtitleSelected { subtitleSelected = sel }
    }

    /// Track ids are `MediaTrack.id`; nil subtitle = off.
    func selectAudio(_ id: Int) {
        engine.selectAudio(id)
        if audioSelected != id { audioSelected = id }
    }
    func selectSubtitle(_ id: Int?) {
        if let id, externalSubtitles.owns(id) {
            engine.selectSubtitle(nil)
            externalSubtitles.select(id) { [weak self] message in
                if let self, self.notice != message { self.notice = message }
            }
        } else {
            externalSubtitles.select(nil)
            engine.selectSubtitle(id)
            if telemetry.subtitle != nil { telemetry.subtitle = nil }
        }
        if subtitleSelected != id { subtitleSelected = id }
    }

    func seek(fraction: Double) {
        guard duration > 0, !isLive else { return }
        let now = CACurrentMediaTime()
        let target = max(0, min(duration, duration * fraction))
        clock.update { $0.time = target }
        seekHold = (target, now + 3.0, now + 10.0)
        startTimer()
        clockAnchor = (target, now, engine.currentTime)
        enqueueSeek(to: target)
        updatePrefetch(at: target, force: true)
    }

    /// Coalesces rapid scrubber taps so at most one engine seek is in flight at a time, preventing
    /// CoreMedia / AudioUnit audio-renderer drops caused by overlapping cancelled seeks.
    func enqueueSeek(to target: Double) {
        pendingSeekTarget = target
        guard seekTask == nil else { return }
        let token = activation
        let taskID = UUID()
        seekTaskID = taskID
        seekTask = Task { @MainActor [weak self] in
            defer {
                if self?.seekTaskID == taskID {
                    self?.seekTask = nil
                    self?.seekTaskID = nil
                }
            }
            while let self, !Task.isCancelled, self.activation == token, let nextTarget = self.pendingSeekTarget {
                self.pendingSeekTarget = nil
                guard self.readyIndex != nil else { return }
                let eng = self.engine
                await eng.seek(to: nextTarget)
                guard !Task.isCancelled, self.activation == token, self.engine === eng else { return }
                if self.pendingSeekTarget == nil, self.wantsPlayback, !self.interrupted {
                    self.activateAudioSession()
                    eng.muted = self.muted
                    if eng.isPaused && !eng.isWaiting {
                        self.play()
                    }
                }
            }
        }
    }

    /// Follow the playhead (seek restarts prefetch from the new position) and refresh the HUD figure.
    func updatePrefetch(at t: Double, force: Bool = false) {
        guard !isExitingOrTornDown else { return }
        guard let i = readyIndex, let tok = prefetchTokens[i] else { return }
        guard force || Date().timeIntervalSince(lastPrefetchPoll) > 1 else { return }
        lastPrefetchPoll = Date()
        if let td = LocalHLSProxy.shared.tdSession(tok) {
            // TDLib stream: seek moves the download window; the buffer layer = bytes TDLib has from here on.
            let d = duration, frac = d > 0 ? t / d : 0
            Task { [weak self] in
                if force { await td.seek(fraction: frac) }
                guard let b = await td.buffered(from: frac), d > 0 else { return }
                await MainActor.run {
                    guard let self, self.readyIndex == i, self.prefetchTokens[i] == tok else { return }
                    self.setPrebuffer(bytes: b.bytes, until: min(d, b.until * d), lowStorage: false)
                }
            }
            return
        }
        // MP4 units are chunk indices; map playback time to a chunk by fraction of the duration.
        let pos: Double
        if chosen[i]?.kind.isProgressiveMP4 == true, duration > 0, let st = LocalHLSProxy.shared.status(tok), st.total >= 0 {
            pos = (t / duration) * Double(LocalHLSProxy.shared.mp4Chunks(tok))
        } else { pos = t }
        LocalHLSProxy.shared.setPosition(tok, pos)
        if let st = LocalHLSProxy.shared.status(tok) {
            let until = chosen[i]?.kind.isProgressiveMP4 == true
                ? min(duration, st.until / Double(max(1, LocalHLSProxy.shared.mp4Chunks(tok))) * duration) : st.until
            setPrebuffer(bytes: st.bytes, until: until, lowStorage: st.lowStorage)
        }
    }

    func setPrebuffer(bytes: Int, until: Double, lowStorage: Bool) {
        guard until.isFinite else { return }
        clock.update { $0.prebufferedUntil = (until * 10).rounded() / 10 }
        // The HUD shows whole megabytes: do not publish every few kilobytes.
        let next = PlaybackTelemetry.Prebuffer(bytes: (bytes >> 20) << 20, until: until.rounded(), lowStorage: lowStorage)
        if next != telemetry.prebuffer { telemetry.prebuffer = next }
    }

    func tick() {
        guard !isExitingOrTornDown else { return }
        guard readyIndex != nil else { return }
        let t = engine.currentTime
        guard t.isFinite else { return }
        let d = engine.duration
        let buffered = engine.bufferedUntil
        let waiting = engine.isWaiting
        let inFlightSeek = seekTask != nil || pendingSeekTarget != nil || engine.isSeeking
        var shown = t
        if let hold = seekHold {
            let now = CACurrentMediaTime()
            let settled = !inFlightSeek && !waiting && (abs(t - hold.target) < 1.5 || now > hold.until)
            if settled || now > hold.hardUntil {
                seekHold = nil
            } else {
                shown = hold.target
            }
        }
        clock.update { s in
            if seekHold != nil || abs(s.time - shown) >= 0.01 { s.time = shown }
            if buffered.isFinite { s.loadedUntil = (buffered * 10).rounded() / 10 }
            if d.isFinite, d > 0, !isLive, abs(d - s.duration) > 0.01 { s.duration = d }
        }
        let stopped = engine.isPaused && !waiting
        if stopped != transportPaused { transportPaused = stopped }
        if waiting != waitingForMedia { waitingForMedia = waiting }
        if stopped && !wantsPlayback && seekHold == nil && seekTask == nil {
            pauseTimer()
            return
        }
        let s = engine.presentationSize
        if s.width > 0, s != videoSize { videoSize = s }
        if !hasFirstFrame, let i = readyIndex, let src = openedSource, engine.droppedVideoTrack {
            if t > 0.05 { carryPosition = (i, t) }
            playbackFailed(i, src: src, container: openedContainer, engine: engine.kind, error: AVError(.decoderNotFound), stalled: false)
            return
        }
        if !hasFirstFrame, (!waiting && !stopped && engine.hasRenderedFrame)
            || (!waiting && !stopped && openedContainer == .audio && t > startPosition + 0.15) {
            hasFirstFrame = true
            watchdog?.cancel()
            if let i = readyIndex {
                attempts[i]?.engines = []
                recordFirstFrame(i)
            }
        }
        let sampleInterval = timer?.timeInterval ?? 0.25
        // Mid-playback black-screen watchdog (#87): if audio/clock keeps advancing while the inline video surface
        // lost its compositor or video track, rebuild the surface in-place first, then failover at the same timestamp.
        if hasFirstFrame, !stopped, !waiting, !inFlightSeek, !pipActive, !backgrounded, !restoringPiP, openedContainer != .audio, t > 0.5,
           !engine.isVideoSurfaceHealthy {
            blackScreenSeconds += sampleInterval
            if !surfaceRecoveryAttempted, blackScreenSeconds >= 1.5 {
                surfaceRecoveryAttempted = true
                engine.recoverVideoSurface()
            } else if blackScreenSeconds >= 3.5, let i = readyIndex, let src = openedSource {
                blackScreenSeconds = 0
                surfaceRecoveryAttempted = false
                if !isLive { carryPosition = (i, t) }
                if canTryOtherEngine(i, src, openedContainer) || PlayerEngineSettings.isLocked() {
                    playbackFailed(i, src: src, container: openedContainer, engine: engine.kind, error: AVError(.decoderNotFound), stalled: false)
                } else {
                    var a = attempts[i] ?? Attempts()
                    a.failures += 1
                    attempts[i] = a
                    if a.failures <= Self.maxFailures {
                        save(force: true)
                        engine.stop()
                        activate(i)
                    } else {
                        playbackFailed(i, src: src, container: openedContainer, engine: engine.kind, error: AVError(.decoderNotFound), stalled: false)
                    }
                }
                return
            }
        } else if blackScreenSeconds > 0 || surfaceRecoveryAttempted {
            blackScreenSeconds = 0
            surfaceRecoveryAttempted = false
        }
        // a minute without trouble earns a fresh failure budget
        if hasFirstFrame, !stopped, !waiting { steady += sampleInterval }
        if steady >= 60, let i = readyIndex, attempts[i] != nil { attempts[i] = nil }
        if hasFirstFrame, !nextPrepared, autoNext, series.source.tvboxUID != nil, d.isFinite, d > 0, d - t <= 60, let i = readyIndex, episodes.indices.contains(i + 1) {
            nextPrepared = true
            Task { [weak self] in _ = try? await self?.prepare(i + 1) }
        }
        let sub = engine.subtitleText ?? externalSubtitles.text(at: shown)
        if sub != telemetry.subtitle { telemetry.subtitle = sub }
        let techInterval: TimeInterval = backgrounded || paused ? 8 : (sampleInterval >= 0.5 ? 4 : 2)
        if Date().timeIntervalSince(lastTech) > techInterval, let i = readyIndex {
            lastTech = Date()
            let stream = chosen[i]
            let eng = engine
            let token = activation
            Task { [weak self] in
                let t = await eng.tech(stream: stream)
                guard let self, self.engine === eng, self.activation == token, self.readyIndex == i else { return }
                if t != self.telemetry.tech { self.telemetry.tech = t }
                let stats = eng.superResolutionStats
                if stats != self.srStats { self.srStats = stats }
                if t.resolution != self.resolutionLabel { self.resolutionLabel = t.resolution }
                if t.hdr != self.nativeHDR {
                    self.nativeHDR = t.hdr
                }
                self.refreshMediaOptions()
                self.refreshPiP()
                self.publishNowPlaying()
            }
        }
        updatePrefetch(at: t)
        save(force: false)
    }

    func save(force: Bool) {
        guard sourceResolver == nil, !channelList else { return }
        guard let i = readyIndex, episodes.indices.contains(i) else { return }
        guard force || Date().timeIntervalSince(lastSave) > 4 else { return }
        // A seek in flight counts from its target; before the first frame the core still reports the old item's clock.
        guard hasFirstFrame || !force else { return }
        let seconds = seekHold?.target ?? (force && !isExitingOrTornDown ? engine.currentTime : time)
        guard seconds.isFinite, seconds > 0 else { return }
        lastSave = Date()
        // Deep links / season switches may carry a bare series; fill title & cover from the loaded detail.
        var rec = series
        if let d = detail {
            if rec.title.isEmpty { rec.title = d.title }
            if rec.cover.isEmpty { rec.cover = d.cover }
            if rec.episodeCount == 0 { rec.episodeCount = max(d.totalEps, d.episodes.count) }
        }
        LibraryStore.shared.record(rec, index: i, ep: episodes[i].ep, seconds: seconds, duration: duration)
        let effSource = Catalog.effectiveSource(for: series.source)
        if let pid = effSource.pluginID {
            let posMs = Int64((seconds * 1000).rounded())
            let durMs = Int64((max(0, duration) * 1000).rounded())
            PluginAccountManager.shared.reportProgressAsync(
                pluginID: pid,
                seriesId: series.seriesId,
                episodeId: episodes[i].vid,
                episodeNumber: episodes[i].ep,
                positionMs: posMs,
                durationMs: durMs,
                accumulatedMs: max(1500, posMs),
                force: force
            )
        } else if effSource == .hongguo {
            let posMs = Int64((seconds * 1000).rounded())
            HongguoWebAccount.shared.reportProgressAsync(
                seriesId: series.seriesId,
                vid: episodes[i].vid,
                episodeNumber: episodes[i].ep,
                positionMs: posMs,
                accumulatedMs: max(1500, posMs),
                force: force
            )
        }
    }
}
