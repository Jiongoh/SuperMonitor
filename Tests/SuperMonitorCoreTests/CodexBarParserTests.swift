import Foundation
import Testing
@testable import SuperMonitorCore

@Suite("CodexBarParser")
struct CodexBarParserTests {
    @Test("Parses Gemini App and Antigravity real payload")
    func parsesGeminiAndAntigravity() throws {
        let json = """
        [
          {
            "provider": "gemini",
            "rateWindowLabels": {
              "primary": "5-hour",
              "secondary": "Weekly"
            },
            "source": "Gemini app",
            "usage": {
              "dataConfidence": "exact",
              "identity": {
                "loginMethod": "Pro",
                "providerID": "gemini"
              },
              "loginMethod": "Pro",
              "primary": {
                "resetsAt": "2026-12-24T09:33:51Z",
                "usedPercent": 0,
                "windowMinutes": 300
              },
              "secondary": {
                "resetsAt": "2026-12-29T09:33:51Z",
                "usedPercent": 0.617358,
                "windowMinutes": 10080
              },
              "tertiary": null,
              "updatedAt": "2026-12-24T05:47:30Z"
            }
          },
          {
            "provider": "antigravity",
            "rateWindowLabels": {
              "primary": "Gemini Models",
              "secondary": "Claude"
            },
            "source": "cli",
            "usage": {
              "extraRateWindows": [
                {
                  "id": "antigravity-quota-summary-gemini-5h",
                  "title": "Gemini 5-hour",
                  "window": {
                    "resetDescription": "You have used some of your 5-hour limit, it will fully refresh in 1 hour, 6 minutes.",
                    "resetsAt": "2026-12-24T06:53:42Z",
                    "usedPercent": 53.286927938461304,
                    "windowMinutes": 300
                  }
                },
                {
                  "id": "antigravity-quota-summary-gemini-weekly",
                  "title": "Gemini weekly",
                  "window": {
                    "resetDescription": "You have used some of your weekly limit, it will fully refresh in 4 days.",
                    "resetsAt": "2026-12-28T05:56:57Z",
                    "usedPercent": 60.44084131717682,
                    "windowMinutes": 10080
                  }
                },
                {
                  "id": "antigravity-quota-summary-3p-5h",
                  "title": "Claude 5-hour",
                  "window": {
                    "usedPercent": 0,
                    "windowMinutes": 300
                  }
                },
                {
                  "id": "antigravity-quota-summary-3p-weekly",
                  "title": "Claude weekly",
                  "window": {
                    "usedPercent": 0,
                    "windowMinutes": 10080
                  }
                }
              ],
              "identity": {
                "providerID": "antigravity"
              },
              "primary": {
                "usedPercent": 60.44084131717682,
                "windowMinutes": 10080
              },
              "secondary": {
                "usedPercent": 0,
                "windowMinutes": 300
              },
              "updatedAt": "2026-12-24T05:47:35Z"
            }
          }
        ]
        """.data(using: .utf8)!

        let parsed = try CodexBarParser.parse(data: json)

        guard case .ready(let gemini) = parsed[.gemini] else {
            Issue.record("Expected Gemini ready report")
            return
        }
        #expect(gemini.planName == "Pro")
        #expect(gemini.source == "Gemini app")
        #expect(gemini.windows.count == 2)
        #expect(gemini.windows[0].title == "5-hour")
        #expect(gemini.windows[0].remainingPercent == 100)
        #expect(abs(gemini.windows[1].remainingPercent - 99.382642) < 0.001)

        guard case .ready(let ag) = parsed[.antigravity] else {
            Issue.record("Expected Antigravity ready report")
            return
        }
        #expect(ag.windows.count == 4)
        #expect(ag.windows[0].groupName == "Gemini Models")
        #expect(ag.windows[2].groupName == "Claude & GPT")
        #expect(ag.tightestWindow?.title == "Gemini weekly")
    }

    @Test("Parses Codex OAuth payload with reset credits")
    func parsesCodexPayload() throws {
        let json = """
        [
          {
            "provider": "codex",
            "rateWindowLabels": {
              "primary": "Session"
            },
            "resetCredits": {
              "available": 1,
              "nextExpiresAt": "2026-12-26T04:00:15Z"
            },
            "source": "oauth",
            "usage": {
              "codexResetCredits": {
                "availableCount": 1,
                "credits": [
                  {
                    "expires_at": "2026-12-26T04:00:15Z",
                    "title": "完全重置（每月）"
                  }
                ]
              },
              "dataConfidence": "exact",
              "loginMethod": "free",
              "primary": {
                "resetDescription": "Jan 23 at 1:49 PM",
                "resetsAt": "2027-01-23T05:49:02Z",
                "usedPercent": 0,
                "windowMinutes": 43200
              },
              "updatedAt": "2026-12-24T05:49:02Z"
            }
          }
        ]
        """.data(using: .utf8)!

        let parsed = try CodexBarParser.parse(data: json, expectedProvider: .codex)
        guard case .ready(let codex) = parsed[.codex] else {
            Issue.record("Expected Codex ready report")
            return
        }
        #expect(codex.planName == "free")
        #expect(codex.source == "oauth")
        #expect(codex.windows.count == 1)
        #expect(codex.resetCredits?.availableCount == 1)
        #expect(codex.resetCredits?.title == "完全重置（每月）")
    }

    @Test("Parses provider error and flags rate limiting")
    func parsesProviderError() throws {
        let json = """
        [
          {
            "error": {
              "code": 1,
              "kind": "provider",
              "message": "HTTP 429 rate limit exceeded"
            },
            "provider": "claude",
            "source": "auto"
          }
        ]
        """.data(using: .utf8)!

        let parsed = try CodexBarParser.parse(data: json, expectedProvider: .claude)
        guard case .error(let message, let isRateLimited) = parsed[.claude] else {
            Issue.record("Expected error state")
            return
        }
        #expect(message.contains("429"))
        #expect(isRateLimited == true)
    }

    @Test("Aggregates token and cache-hit events across 30m/24h/30d buckets")
    func aggregatesTokenTrendBuckets() {
        let now = Date(timeIntervalSince1970: 1_766_560_000)
        let events = [
            TokenUsageEvent(
                timestamp: now.addingTimeInterval(-600), // 10 min ago
                uncachedInputTokens: 3_000,
                outputTokens: 1_000,
                cacheReadTokens: 96_000
            ),
            TokenUsageEvent(
                timestamp: now.addingTimeInterval(-3_600 * 5), // 5 hours ago
                uncachedInputTokens: 5_000,
                outputTokens: 2_000,
                cacheReadTokens: 43_000
            )
        ]

        let m30 = TokenTrendAggregator.aggregate(events: events, provider: .antigravity, range: .m30, now: now)
        #expect(m30.buckets.count == 15)
        #expect(m30.sumTotalTokens == 100_000)
        #expect(m30.sumCachedTokens == 96_000)
        #expect(abs(m30.cacheHitRate - 0.96) < 0.001)

        let h24 = TokenTrendAggregator.aggregate(events: events, provider: .antigravity, range: .h24, now: now)
        #expect(h24.buckets.count == 24)
        #expect(h24.sumTotalTokens == 150_000)
        #expect(h24.sumCachedTokens == 139_000)
    }

    @Test("Calibrates exact USD/1M rates from codexbar cost single-model rows")
    func calibratesExactCodexBarPricing() {
        let rows = [
            CodexBarDailyCostRow(
                date: "2026-12-18",
                modelsUsed: ["gemini-4-neon"],
                inputTokens: 1_711_294,
                cacheReadTokens: 37_225_533,
                outputTokens: 94_936,
                reasoningTokens: 71_585,
                totalCostUSD: 13.21552695
            ),
            CodexBarDailyCostRow(
                date: "2026-12-21",
                modelsUsed: ["gemini-4-neon"],
                inputTokens: 1_439_606,
                cacheReadTokens: 11_909_357,
                outputTokens: 38_754,
                reasoningTokens: 48_002,
                totalCostUSD: 7.40656155
            ),
            CodexBarDailyCostRow(
                date: "2026-12-22",
                modelsUsed: ["gemini-4-neon"],
                inputTokens: 1_971_829,
                cacheReadTokens: 16_669_780,
                outputTokens: 149_573,
                reasoningTokens: 70_962,
                totalCostUSD: 11.72400900
            )
        ]

        let rates = CodexBarPricingCalibrator.calibrate(rows: rows, provider: .antigravity, inputIncludesCache: false)
        #expect(rates.count == 1)
        #expect(rates[0].modelName == "gemini-4-neon")
        #expect(rates[0].isCalibratedFromCodexBar == true)
        #expect(abs(rates[0].inputPerMillionUSD - 3.0) < 0.01)
        #expect(abs(rates[0].cacheReadPerMillionUSD - 0.15) < 0.01)
        #expect(abs(rates[0].outputPerMillionUSD - 15.0) < 0.05)

        // Verify cache savings math ($3.00 - $0.15 = $2.85 per 1M cache reads)
        let savings = rates[0].cacheSavingsUSD(cacheRead: 1_000_000)
        #expect(abs(savings - 2.85) < 0.01)
    }

    @Test("Deduplicates low-quota alerts per reset cycle and notifies on reset recovery")
    func evaluatesAndDeduplicatesQuotaAlerts() {
        var evaluator = QuotaAlertEvaluator()
        let settings = AlertSettings(
            isEnabled: true,
            warningThresholdPercent: 20,
            criticalThresholdPercent: 10,
            notifyOnResetRecovery: true
        )
        let resetAt = Date(timeIntervalSince1970: 1_766_600_000)

        func makeReport(usedPercent: Double, reset: Date = resetAt) -> ProviderQuotaReport {
            ProviderQuotaReport(
                provider: .antigravity,
                source: "cli",
                planName: nil,
                dataConfidence: "exact",
                windows: [
                    QuotaWindow(
                        id: "antigravity.gemini-5h",
                        provider: .antigravity,
                        groupName: "Gemini Models",
                        title: "Gemini 5-hour",
                        windowMinutes: 300,
                        usedPercent: usedPercent,
                        resetsAt: reset,
                        resetDescription: nil
                    )
                ],
                resetCredits: nil,
                updatedAt: Date()
            )
        }

        // 1. Healthy (50% used -> 50% left): no alert
        #expect(evaluator.evaluate(report: makeReport(usedPercent: 50), settings: settings).isEmpty)

        // 2. Drops to 18% remaining -> triggers warning once
        let warn1 = evaluator.evaluate(report: makeReport(usedPercent: 82), settings: settings)
        #expect(warn1.count == 1)
        #expect(warn1[0].kind == .warning)

        // 3. Still at 15% remaining in same reset cycle -> deduplicated (no spam)
        #expect(evaluator.evaluate(report: makeReport(usedPercent: 85), settings: settings).isEmpty)

        // 4. Drops to 8% remaining -> escalates to critical once
        let crit1 = evaluator.evaluate(report: makeReport(usedPercent: 92), settings: settings)
        #expect(crit1.count == 1)
        #expect(crit1[0].kind == .critical)
        #expect(evaluator.evaluate(report: makeReport(usedPercent: 95), settings: settings).isEmpty)

        // 5. Reset window refreshes back to 100% remaining -> triggers recovery notification once
        let nextReset = resetAt.addingTimeInterval(5 * 3600)
        let rec = evaluator.evaluate(report: makeReport(usedPercent: 0, reset: nextReset), settings: settings)
        #expect(rec.count == 1)
        #expect(rec[0].kind == .recovered)
        #expect(evaluator.evaluate(report: makeReport(usedPercent: 0, reset: nextReset), settings: settings).isEmpty)
    }

    @Test("Parses and compares SemanticVersion tags accurately")
    func comparesSemanticVersions() {
        let dev = SemanticVersion(parsing: "0.1.0-dev")!
        let v010 = SemanticVersion(parsing: "v0.1.0")!
        let v020 = SemanticVersion(parsing: "v0.2.0")!
        let v100 = SemanticVersion(parsing: "1.0.0")!

        #expect(dev < v010)
        #expect(v010 < v020)
        #expect(v020 < v100)
        #expect(SemanticVersion(parsing: "0.2.0") == v020)
        #expect(SemanticVersion(parsing: "not-a-version") == nil)
    }

    @Test("Parses GitHub Release payload, matches arm64 zip + sha256, and validates URLs")
    func parsesGitHubReleaseAndChecksums() throws {
        let json = """
        {
          "tag_name": "v0.2.0",
          "name": "SuperMonitor v0.2.0",
          "body": "- Added native GitHub auto-updater",
          "html_url": "https://github.com/Jiongoh/SuperMonitor/releases/tag/v0.2.0",
          "published_at": "2026-12-25T10:00:00Z",
          "assets": [
            {
              "name": "SuperMonitor-0.2.0-arm64.dmg",
              "browser_download_url": "https://github.com/Jiongoh/SuperMonitor/releases/download/v0.2.0/SuperMonitor-0.2.0-arm64.dmg",
              "size": 2100000
            },
            {
              "name": "SuperMonitor-0.2.0-arm64.zip",
              "browser_download_url": "https://github.com/Jiongoh/SuperMonitor/releases/download/v0.2.0/SuperMonitor-0.2.0-arm64.zip",
              "size": 1950000
            },
            {
              "name": "SuperMonitor-0.2.0-arm64.zip.sha256",
              "browser_download_url": "https://github.com/Jiongoh/SuperMonitor/releases/download/v0.2.0/SuperMonitor-0.2.0-arm64.zip.sha256",
              "size": 96
            }
          ]
        }
        """.data(using: .utf8)!

        let release = try GitHubReleaseParser.parseLatestRelease(data: json, preferredArch: "arm64")
        #expect(release.version == SemanticVersion(major: 0, minor: 2, patch: 0))
        #expect(release.zipAsset?.name == "SuperMonitor-0.2.0-arm64.zip")
        #expect(release.sha256Asset?.name == "SuperMonitor-0.2.0-arm64.zip.sha256")
        #expect(release.dmgAsset?.name == "SuperMonitor-0.2.0-arm64.dmg")
        #expect(GitHubReleaseParser.isTrustedGitHubDownloadURL(release.zipAsset!.downloadURL))
        #expect(!GitHubReleaseParser.isTrustedGitHubDownloadURL(URL(string: "http://github.com/a.zip")!))
        #expect(!GitHubReleaseParser.isTrustedGitHubDownloadURL(URL(string: "https://evil.example.com/a.zip")!))

        let validHash = String(repeating: "a", count: 64)
        let parsed = GitHubReleaseParser.parseSHA256Text(
            "\(validHash)  SuperMonitor-0.2.0-arm64.zip\n",
            expectedFileName: "SuperMonitor-0.2.0-arm64.zip"
        )
        #expect(parsed == validHash)
        #expect(GitHubReleaseParser.parseSHA256Text("not-a-hash") == nil)
    }

    @Test("Normalizes project URIs and classifies temporary chat directories")
    func normalizesProjectPaths() {
        #expect(
            ProjectPathNormalizer.parseWorkspaceURIsJSON(#"["file:///Users/dev/Projects/VPS%20Status"]"#)
                == "/Users/dev/Projects/VPS Status"
        )
        #expect(ProjectPathNormalizer.normalizeRawPath("outside-of-project") == nil)
        #expect(ProjectPathNormalizer.isTemporaryChatPath("/Users/dev/Documents/Codex/2026-12-09/ban") == true)
        #expect(ProjectPathNormalizer.isTemporaryChatPath("/Users/dev") == true)
        #expect(ProjectPathNormalizer.isTemporaryChatPath("/Users/dev/Projects/SuperMonitor") == false)
    }

    @Test("Aggregates cross-agent per-project tokens, USD cost, cache savings, and filters")
    func aggregatesCrossAgentProjectUsage() {
        let now = Date(timeIntervalSince1970: 1_766_900_000)
        let agRate = ModelPricingRate(
            modelName: "gemini-4-neon",
            inputPerMillionUSD: 3.0,
            cacheReadPerMillionUSD: 0.15,
            outputPerMillionUSD: 15.0,
            isCalibratedFromCodexBar: true
        )
        let codexRate = ModelPricingRate(
            modelName: "codex-default",
            inputPerMillionUSD: 1.5,
            cacheReadPerMillionUSD: 0.15,
            outputPerMillionUSD: 12.0,
            isCalibratedFromCodexBar: true
        )

        let eventsByProvider: [AgentProvider: [TokenUsageEvent]] = [
            .antigravity: [
                // 2h ago in SuperMonitor (1M tokens: 50k uncached, 50k out, 900k cached)
                TokenUsageEvent(
                    timestamp: now.addingTimeInterval(-7_200),
                    model: "gemini-4-neon",
                    uncachedInputTokens: 50_000,
                    outputTokens: 50_000,
                    cacheReadTokens: 900_000,
                    projectPath: "/Users/dev/Projects/SuperMonitor",
                    sessionID: "ag-1"
                ),
                // 40 days ago in OldProject (should only show in .all)
                TokenUsageEvent(
                    timestamp: now.addingTimeInterval(-40 * 86_400),
                    model: "gemini-4-neon",
                    uncachedInputTokens: 100_000,
                    outputTokens: 20_000,
                    cacheReadTokens: 380_000,
                    projectPath: "/Users/dev/Projects/OldProject",
                    sessionID: "ag-old"
                ),
                // Outside-of-project chat -> unattributed
                TokenUsageEvent(
                    timestamp: now.addingTimeInterval(-3_600),
                    model: "gemini-4-neon",
                    uncachedInputTokens: 10_000,
                    outputTokens: 5_000,
                    cacheReadTokens: 85_000,
                    projectPath: nil,
                    sessionID: "ag-chat"
                )
            ],
            .codex: [
                // Same SuperMonitor project (500k tokens) -> merges cleanly with Antigravity!
                TokenUsageEvent(
                    timestamp: now.addingTimeInterval(-1_800),
                    model: "codex-default",
                    uncachedInputTokens: 40_000,
                    outputTokens: 10_000,
                    cacheReadTokens: 450_000,
                    projectPath: "/Users/dev/Projects/SuperMonitor",
                    sessionID: "cx-1"
                ),
                // Codex temporary chat directory -> unattributed
                TokenUsageEvent(
                    timestamp: now.addingTimeInterval(-1_200),
                    model: "codex-default",
                    uncachedInputTokens: 5_000,
                    outputTokens: 5_000,
                    cacheReadTokens: 40_000,
                    projectPath: "/Users/dev/Documents/Codex/2026-12-28/scratch",
                    sessionID: "cx-tmp"
                )
            ]
        ]

        let rates: [AgentProvider: [ModelPricingRate]] = [
            .antigravity: [agRate],
            .codex: [codexRate]
        ]

        // 1. All-time merged report
        let allReport = ProjectUsageAggregator.aggregate(
            eventsByProvider: eventsByProvider,
            ratesByProvider: rates,
            range: .all,
            filter: .all,
            sortMode: .tokens,
            now: now
        )
        #expect(allReport.projects.count == 2)
        #expect(allReport.projects[0].displayName == "SuperMonitor")
        #expect(allReport.projects[0].totalTokens == 1_500_000)
        #expect(allReport.projects[0].cachedTokens == 1_350_000)
        #expect(abs(allReport.projects[0].cacheHitRate - 0.90) < 0.001)
        #expect(allReport.projects[0].sessionCount == 2)
        #expect(allReport.projects[0].providerBreakdowns.count == 2)
        #expect(allReport.projects[0].providerBreakdowns[0].provider == .antigravity)
        #expect(allReport.projects[0].providerBreakdowns[0].primaryModelName == "gemini-4-neon")
        #expect(allReport.projects[0].providerBreakdowns[1].primaryModelName == "codex-default")
        #expect(abs(allReport.projects[0].providerBreakdowns[0].shareOfProjectTokens - (1_000_000.0 / 1_500_000.0)) < 0.001)
        #expect(allReport.unattributed?.totalTokens == 150_000)
        #expect(allReport.grandTotalTokens == 2_150_000)

        // 2. 24h range excludes 40-day-old OldProject
        let h24Report = ProjectUsageAggregator.aggregate(
            eventsByProvider: eventsByProvider,
            ratesByProvider: rates,
            range: .h24,
            filter: .all,
            sortMode: .tokens,
            now: now
        )
        #expect(h24Report.projects.count == 1)
        #expect(h24Report.projects[0].displayName == "SuperMonitor")

        // 3. Codex-only filter isolates Codex contribution
        let codexOnly = ProjectUsageAggregator.aggregate(
            eventsByProvider: eventsByProvider,
            ratesByProvider: rates,
            range: .all,
            filter: .codex,
            sortMode: .tokens,
            now: now
        )
        #expect(codexOnly.projects.count == 1)
        #expect(codexOnly.projects[0].totalTokens == 500_000)
        #expect(codexOnly.unattributed?.totalTokens == 50_000)
    }
}
