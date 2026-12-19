import Foundation

/// Built-in product changelog from 0.0.1 through the current train.
enum AppChangelog {
    struct Release: Identifiable, Hashable {
        let version: String
        let title: String
        let dateLabel: String
        let notes: [String]
        var id: String { version }
    }

    /// Newest first.
    static let releases: [Release] = [
        Release(
            version: "4.3.36",
            title: "VPS phone link",
            dateLabel: "2026-12-19",
            notes: [
                "Worker heartbeat now carries pending admin actions, so the VPS can reach the phone even if the wake stream drops",
                "Admin panel: ping, wake, and cancel the linked phone worker",
                "Phone reports battery, Low Power Mode, app state, and free disk on each check-in",
            ]
        ),
        Release(
            version: "4.3.35",
            title: "Store bag proxy identity encoding",
            dateLabel: "2026-12-18",
            notes: [
                "VPS bag proxy forces Accept-Encoding: identity upstream so Apple gzip cannot break base64 plist",
            ]
        ),
        Release(
            version: "4.3.34",
            title: "Store bag proxy hardened",
            dateLabel: "2026-12-18",
            notes: [
                "Bag proxy v3: SSRF/path gates, base64 validation, rate + inflight caps, header injection strip",
                "Prefer-VPS-first mode, timeout fallback, cooldown after repeated proxy failures",
                "Authenticate paths removed from proxy allowlist — bag/buyProduct only",
            ]
        ),
        Release(
            version: "4.3.33",
            title: "VPS Store proxy, Live Activity & admin actions",
            dateLabel: "2026-12-18",
            notes: [
                "Store bag proxy v2: VPS egress + Apple redirect hops on DownloadDispatch/buyProduct 403/421",
                "Website decrypt jobs drive Dynamic Island / Live Activity with claim → progress → done",
                "Admin panel: force update, push popup, or retry last failed decrypt job onto a linked phone",
            ]
        ),
        Release(
            version: "4.3.32",
            title: "Arcade license, FairPlay SINFs & Store polish",
            dateLabel: "2026-12-18",
            notes: [
                "Fixed Apple Arcade HTTP 403 download failures, including historical versions and automatic license acquire",
                "CDN HTTP 403 after bag: re-license → fresh download URL → resume once",
                "Fixed FairPlay decryption failures on free apps such as Google caused by universal UUID SINFs",
                "Background silent two-factor verification first, plus iPad keyboard recovery and dismiss bounce damping",
                "Preserved pre-delisting version history for re-listed apps — badge + pin on kept evids",
                "Wi‑Fi transfer uses Multipeer resources for large IPAs; Library → Send Nearby",
                "Removed zip document association while keeping IPA Open In",
            ]
        ),
        Release(
            version: "4.3.31",
            title: "Wi‑Fi transfer, package tools & install polish",
            dateLabel: "2026-12-18",
            notes: [
                "Bidirectional Wi‑Fi transfer, local IPA repackager & deep package inspector",
                "Optional ultra-low-power background location keep-alive",
                "Airplane-mode-free cellular native install workflow & loopback Shortcuts action",
                "Quick account switcher polish, dual-page auto-install sync & icon cache fix",
            ]
        ),
        Release(
            version: "4.3.30",
            title: "Version 3.8.9 (build 389)",
            dateLabel: "2026-12-12",
            notes: [
                "Bump marketing version to 3.8.9 (build 389) across app / widget / tunnel",
                "Fix Sign/decrypt EXC_BREAKPOINT on zip store Data slices (machOIsEncrypted)",
                "Website decrypt: worker heartbeat persist, queue const fix, uN…[DELvEK.BoT].ipa names",
            ]
        ),
        Release(
            version: "4.3.29",
            title: "Version 3.8.8 (PR #388)",
            dateLabel: "2026-12-11",
            notes: [
                "Bump marketing version to 3.8.8 (build 388) across app / widget / tunnel",
                "Welcome FairPlay initializer: clean boot log, username license, User access licensed",
            ]
        ),
        Release(
            version: "4.3.28",
            title: "Library IPA import that actually opens",
            dateLabel: "2026-12-06",
            notes: [
                "Library + / Import IPA uses the UIKit Files picker (Menu no longer swallows SwiftUI fileImporter)",
                "Open In / Share → AirShare imports .ipa/.pkg/.zip into Library",
                "Document types registered so Files offers AirShare for IPA packages",
            ]
        ),
        Release(
            version: "4.3.27",
            title: "Intricate mail — grant notify",
            dateLabel: "2026-12-05",
            notes: [
                "Granting premium or changing role auto-sends mail + optional popup",
                "Templates for premium / role / welcome; Send Mail can pair a popup",
                "AS Admin toggles: Mail on grant · Popup on grant",
            ]
        ),
        Release(
            version: "4.3.26",
            title: "Mail reply & send UI",
            dateLabel: "2026-12-05",
            notes: [
                "Conversation sheet with pinned reply dock",
                "Admin Send Mail: audience picker, preview, expandable reply threads",
            ]
        ),
        Release(
            version: "4.3.25",
            title: "Mail replies + admin-only send",
            dateLabel: "2026-12-05",
            notes: [
                "Reply to AirShare mail from the message sheet",
                "Only admins can send mail to devices (POST /admin/mail)",
                "Operator Send Mail console lists replies per AS code",
            ]
        ),
        Release(
            version: "4.3.24",
            title: "Mail UI restyle",
            dateLabel: "2026-12-05",
            notes: [
                "AirShare canvas Mail inbox — hero, open rows, no grey cards",
                "Dark branded message sheet matching popup chrome",
            ]
        ),
        Release(
            version: "4.3.23",
            title: "In-app Mail + notifications",
            dateLabel: "2026-12-05",
            notes: [
                "Settings → Mail inbox tied to your AS License",
                "Local notifications + badge for new messages",
                "Admins POST /admin/mail to everyone or specific codes / roles",
            ]
        ),
        Release(
            version: "4.3.22",
            title: "Targeted in-app popups",
            dateLabel: "2026-12-05",
            notes: [
                "Push popups to specific AS License codes, vendor IDs, or roles",
                "GET /popups filters per device; POST /admin/popups appends a targeted sheet",
            ]
        ),
        Release(
            version: "4.3.21",
            title: "About redesign + pushable popups",
            dateLabel: "2026-12-05",
            notes: [
                "About matches AirShare credits / sponsors layout",
                "What's New is an in-app popup sheet (Done + drag)",
                "Push announcements to devices via https://airshare.lol/popups",
            ]
        ),
        Release(
            version: "4.3.20",
            title: "Storage: device space + apps to delete",
            dateLabel: "2026-12-05",
            notes: [
                "Settings → Storage shows this iPhone’s used/free capacity",
                "Apps to delete uninstalls device apps; Library packages deletes IPAs",
                "Returning to Storage refreshes free space after deletes",
            ]
        ),
        Release(
            version: "4.3.19",
            title: "Settings controllers & clear rows",
            dateLabel: "2026-12-05",
            notes: [
                "Settings rows sit on the canvas — no grey section cards",
                "App Icon section shows the live Home Screen icon separately from General",
                "Help hub (AirGuide / Changelog / About), Storage cleanup, Display → Process indicator",
            ]
        ),
        Release(
            version: "4.3.18",
            title: "AirGuide — on-device help",
            dateLabel: "2026-12-05",
            notes: [
                "Settings → AirGuide: fast local topic search for Sign, Library, decrypt, AS License",
                "Guide pack syncs from https://airshare.lol/guide (Wi‑Fi-first; Sync Now works on data)",
                "AirGuide persona: sharp on-device voice — tagline, greetings, and topic asides",
            ]
        ),
        Release(
            version: "4.3.17",
            title: "Library Import IPA & Edit",
            dateLabel: "2026-12-05",
            notes: [
                "Library + menu: Import IPA / Import from URL (Browse-style Edit for delete)",
                "Removed the old No Downloads placeholder with missing localization keys",
            ]
        ),
        Release(
            version: "4.3.16",
            title: "AS License host → airshare.lol",
            dateLabel: "2026-12-05",
            notes: [
                "License, updates, and AS Admin panel talk to https://airshare.lol",
            ]
        ),
        Release(
            version: "4.3.15",
            title: "Full AirShare identity & AS License",
            dateLabel: "2026-12-05",
            notes: [
                "Bundle ID lol.airshare.app + product name AirShare",
                "Credit watermark: AirShare.lol Made by ᴍƦᴢᴇꜰΛ",
                "UnL License renamed to AS License; codes mint as AS-XXXXX-XXX-XX",
                "Build integrity hash reported to license API for tamper detection",
            ]
        ),
        Release(
            version: "4.3.14",
            title: "AirShare rebrand & onboarding",
            dateLabel: "2026-12-05",
            notes: [
                "Home-screen AppIcon with edge-aligned orange border + transparent in-app AirShare mark",
                "AirShare first-launch onboarding (DEVICE PASS, local zsign, DELvEKBot / DELvEK.NET links)",
                "Display name AirShare; FastDecryptBot link replaced with @DELvEKBot",
            ]
        ),
        Release(
            version: "4.3.13",
            title: "Platform slice: packs, jobs, admin dashboards",
            dateLabel: "2026-12-04",
            notes: [
                "Remote kill-switch policy packs (overnight inject/sign lock)",
                "Durable /v1/jobs with resume checkpoints",
                "Admin retention sparks, feature matrix, people clusters, funnel, gift grants",
                "Cold-start What's New sheet + Library download failure doctor",
            ]
        ),
        Release(
            version: "4.3.12",
            title: "Mac download auth & Sources canvas",
            dateLabel: "2026-12-04",
            notes: [
                "#242 Fix Mac Library download auth fallback (classic DownloadDispatch + Retry session refresh)",
                "#241 Clear opaque Sources list rows so ContentCanvasBackground shows through",
            ]
        ),
        Release(
            version: "4.3.11",
            title: "UnL entitlements & abuse controls",
            dateLabel: "2026-12-04",
            notes: [
                "#240 Feature flags, ban/revoke, and D1/D7/D30 retention metrics (no device limits)",
            ]
        ),
        Release(
            version: "4.3.10",
            title: "UnL Admin activity terminal",
            dateLabel: "2026-12-04",
            notes: [
                "#239 Per-install UnL Admin activity terminal with filters",
                "#238 Track Apple ID names and admin IP metadata",
                "#237 Clarify UnL admin rows as installs and codes",
            ]
        ),
        Release(
            version: "4.3.9",
            title: "Browse canvas & premium countdown",
            dateLabel: "2026-12-04",
            notes: [
                "#236 Match source detail background to Browse canvas",
                "#235 Fix premium init order and polish top chrome spacing",
                "#234 Show live Premium countdown under Role",
            ]
        ),
        Release(
            version: "4.3.8",
            title: "Airshare logo & release changelog",
            dateLabel: "2026-12-04",
            notes: [
                "Replace in-app AppLogo and home-screen AppIcon with Airshare A mark",
                "Add Settings › Changelog covering 0.0.1 through current",
            ]
        ),
        Release(
            version: "4.3.7",
            title: "Accent wash & Airshare seals",
            dateLabel: "2026-12-04",
            notes: [
                "#228 Accent wash on all views + Airshare CertSeal / AppLogo",
            ]
        ),
        Release(
            version: "4.3.6",
            title: "Version 0.1.0 release train",
            dateLabel: "2026-12-04",
            notes: [
                "#227 Bump version to 0.1.0 (build 10)",
            ]
        ),
        Release(
            version: "4.3.5",
            title: "Cross-device Library parity",
            dateLabel: "2026-12-04",
            notes: [
                "#226 Cross-device Library parity for Vision / TV / Watch / Mac",
            ]
        ),
        Release(
            version: "4.3.4",
            title: "Content Look stability",
            dateLabel: "2026-12-04",
            notes: [
                "#225 Fix Content Look crash when scrolling the settings list",
            ]
        ),
        Release(
            version: "4.3.3",
            title: "Floating chrome clip fixes",
            dateLabel: "2026-12-04",
            notes: [
                "#224 Clip floating top bar so grey corners don’t stick out",
            ]
        ),
        Release(
            version: "4.3.2",
            title: "Mac unwrap & IPA extract",
            dateLabel: "2026-12-04",
            notes: [
                "#222 Harden IPA extract + route Mac packages through StoreAgent unwrap",
                "#223 Harden Mac unwrap lifecycle: GUID binding, atomic commit, dpInfo retry",
            ]
        ),
        Release(
            version: "4.3.1",
            title: "Sound effects library",
            dateLabel: "2026-12-04",
            notes: [
                "#221 Sound Effects library with previews and per-cue mutes",
            ]
        ),
        Release(
            version: "4.3.0",
            title: "Look toolkit & account dropdown",
            dateLabel: "2026-12-04",
            notes: [
                "#216 Restore Particles/Grid dynamic backgrounds above tab pages",
                "#217 Chrome Look toolkit with solid Content Look (no Island/glass)",
                "#218 Content Look: type, curated icons, layout cleanup (no rebranding)",
                "#219 Account dropdown: Sign Out corner, bundle footer, no scroll",
                "#220 Hug account dropdown — kill signed-out empty gap",
            ]
        ),
        Release(
            version: "4.2.0",
            title: "Account chip & decrypt search",
            dateLabel: "2026-12-03 – 2026-12-04",
            notes: [
                "#209 Fix Install Method clipping under floating tab bar",
                "#210 Show user role on Settings account chip",
                "#211 Apple ID Login dropdown for signed-out + Look customization",
                "#212 Decrypt search stays in chrome without pill background",
                "#213 Account chip role badge without truncation",
                "#214 Browse cards: size/version beside download, scrollable description",
                "#215 Fix AppStoreCTL when Dopamine jbserver XPC PERSONA_FIX is unavailable",
            ]
        ),
        Release(
            version: "4.1.0",
            title: "Device packages & chrome settings",
            dateLabel: "2026-12-03",
            notes: [
                "#201 Simplify chrome settings: compact bar, dropdowns, session Giphy backgrounds",
                "#202 Compact Packages-by-Device picker into detail meta column",
                "#203 Attach Decrypt search to top bar as slim chrome strip",
                "#204 Move Apple ID login into Administration dropdown",
                "#205 Apple ID Login chip over UnL; clear Settings General list",
                "#206 Restore Settings list from General down",
                "#207 Chrome bar GIF backgrounds: independent top/bottom zoom & pan",
                "#208 Float Decrypt search bar outside top chrome",
            ]
        ),
        Release(
            version: "4.0.0",
            title: "Dopamine CTL & Apple ID 2FA",
            dateLabel: "2026-12-03",
            notes: [
                "#191 Fall back to Store CDN + FairPlay when AppStoreCTL spawn hits EPERM",
                "#192 Elevate Prefer AppStoreCTL on Dopamine 26 (PERSONA_FIX + trust)",
                "#193 Fix Dopamine 26 CTL spawn to match TrollStore spawnRoot + jbclient",
                "#194 Fix Apple ID 2FA not showing after session expiry / logout",
                "#195 Gate Prefer AppStoreCTL to jailbreak / Dopamine / TrollStore only",
                "#196 Compact device package picker with live metadata",
                "#197 Scrollable description and version changelogs",
                "#198 Show subtle empty state when version has no release notes",
                "#199 Align multi-device fetch+decrypt with ipatool acquisition paths",
                "#200 Restore pre-#186 iPhone/iPad Store download and purchase",
            ]
        ),
        Release(
            version: "3.3.0",
            title: "Store acquisitions & FairPlay",
            dateLabel: "2026-12-02",
            notes: [
                "#180 Edge border color modes: any color, mismatch, rainbow",
                "#181 Process indicators beyond an edge line (capsule, ambient, corners, orb)",
                "#182 Stop main Build IPA cancel-in-progress mid-compile",
                "#183 Fix CGFloat % compile break in chaseStroke",
                "#184 Edge rim fix, Mac dpInfo fallback, all-device IPA lookup",
                "#185 Key version cache by device family; preflight Mac dpInfo v3",
                "#186 Hand-roll Store acquisitions for multi-device families",
                "#187 Refresh app detail metadata for the selected device storefront",
                "#188 Fetch and FairPlay-decrypt non-phone Store acquisitions",
                "#189 Hand-roll FairPlay for TV/Watch/Vision device acquisitions",
            ]
        ),
        Release(
            version: "3.2.0",
            title: "Floating chrome & edge indicators",
            dateLabel: "2026-12-02",
            notes: [
                "#170 Run AppStoreCTL as Dopamine-backed background decrypt worker",
                "#171 Show TestFlight Apple ID storefront country in session chrome",
                "#172 Expand Decrypt device picker beyond iPhone and iPad",
                "#173 Hand-roll TV/Watch/Mac/Vision platform-pinned fetch + Mac unwrap",
                "#174 Harden TV/Watch/Mac/Vision decrypt after device-family merge",
                "#175 Tighten Watch validation, ZIP filename, and refuse synthetic SINFs",
                "#176 Propagate resolved track IDs through purchase and ownership",
                "#177 Harden device-family persistence, gates, unwrap, search, and tests",
                "#178 Floating-only chrome with heavy tab & top-bar customization",
                "#179 Edge-border process indicator for notch / Dynamic Island settings",
            ]
        ),
        Release(
            version: "3.1.0",
            title: "Multi-device families (TV/Watch/Mac/Vision)",
            dateLabel: "2026-11-30 – 2026-12-01",
            notes: [
                "#160 Telegram invites: checkmarks, Decrypt/Sign long-press, Apple ID auto-join",
                "#161 Fix MainActor isolation breaking Telegram invite enrichment build",
                "#162 TestFlight Apps sheet: search icon, session chrome, My Apps, Library download",
                "#163 TestFlight opens Apps sheet first; tab counts; hide channel chrome",
                "#164 Remove grey background on TestFlight account chrome",
                "#165 Fix missing app icons in Delisted and TestFlight My Apps",
                "#166 Make in-app AppStoreCTL closer to terminal decrypt",
                "#167 Harden AppStoreCTL against the nine common failure modes",
                "#168 Fix persona spawnattr pointer types for Darwin Swift",
                "#169 Fix FairPlay ENOMEM / AppStoreCTL spawn EPERM dead-ends",
            ]
        ),
        Release(
            version: "3.0.0",
            title: "AppStoreCTL hardening",
            dateLabel: "2026-11-30",
            notes: [
                "#149 Float Sign sheet; show certificate display name",
                "#150 Keep versions and Store inject after repo download",
                "#152 Kick-style glitch splash onboarding",
                "#153 App icon colors + transparent logo for glitch splash",
                "#154 Extend Delisted Apps sheet",
                "#155 TestFlight icon beside Decrypt phone filter",
                "#156 Live delisted name search in Delisted Apps sheet",
                "#157 Search TestFlight catalog by name / bundle / trackId",
                "#158 Public TestFlight invites from Telegram channels",
                "#159 Telegram TestFlight invites: real names, icons, ownership",
            ]
        ),
        Release(
            version: "2.3.0",
            title: "TestFlight live search & Telegram invites",
            dateLabel: "2026-11-30",
            notes: [
                "#139 Restyle install card to AirShare Home Screen tile",
                "#140 Restyle Settings certificates UI to match AirShare",
                "#141 Add Create free Apple ID for App Store storefront fetch",
                "#142 Create Free Apple ID + session storefront fetch",
                "#143 Remove Telegram Worker from the app",
                "#145 Float download graph; remove Sign sheet X",
                "#146 Enable Sign sheet Repackage for unsigned IPA export",
                "#144 Fix Library clipping under floating tab bar",
                "#147 Float repo detail versions; black Download / Sign bar",
                "#148 Show Store DECRYPT/PACK on the graph view",
            ]
        ),
        Release(
            version: "2.2.0",
            title: "Glitch onboarding & Delisted",
            dateLabel: "2026-11-30",
            notes: [
                "#129 Uninstall App Store copy after successful decrypt",
                "#130 Restore Install Log activity cards",
                "#131 Restore top-bar two-tone, back chevron, Library float",
                "#132 Fix AppStoreCTL no-op from version sheet",
                "#133 Direct download / AppStoreCTL — no choice menu",
                "#134 Add Import Certificate to Settings",
                "#135 Fix AppStoreCTL prefer path on iOS 16 jailbreak (no FairPlay ENOMEM fallback)",
                "#136 AppStoreCTL: terminal-parity shell invoke (missed from #135 squash)",
                "#137 Fix iOS build: drop unavailable posix_spawn chdir",
                "#138 Restore solid black Sign sheet title bar",
            ]
        ),
        Release(
            version: "2.1.0",
            title: "Sign sheet & repo detail polish",
            dateLabel: "2026-11-30",
            notes: [
                "#120 Install Log: privilege/fingerprint icons + activity feed",
                "#121 Keep decrypt/sign timelines fully collapsed",
                "#122 Activity log: sign, library decrypt, Signed installs",
                "#123 Stream all decrypt/sign log phases live",
                "#124 Fix AppStoreCTL archive: DecryptLog() has no title init",
                "#125 Fix native Setup closing the app",
                "#126 Match AirShare native Setup path",
                "#127 Install Log: one continual fingerprint feed",
                "#128 Float top bars like the tab pill; remove Browse back chrome",
            ]
        ),
        Release(
            version: "2.0.0",
            title: "Certificates & free Apple ID",
            dateLabel: "2026-11-30",
            notes: [
                "#110 Match decrypt console footer to detail bar credit style",
                "#111 Hide Decrypt latest + inject when App Store listing is missing",
                "#112 Repo detail: hide on-device versions, swap graph ↔ versions on scroll",
                "#113 Fix Assets.car IPA icons and support iOS 16.1",
                "#114 Add AppStoreCTL for jailbroken free-app decrypt",
                "#115 Fix empty-injectables failing Decrypt latest & inject",
                "#116 Hide Decrypt latest when repo already matches Store",
                "#117 Restyle source browse top bar to AirShare chrome",
                "#118 Fix AppStoreCTL console compile (DecryptLog ObservedObject)",
                "#119 Fix Settings list clipped by floating tab bar",
            ]
        ),
        Release(
            version: "1.3.0",
            title: "Native Setup & float chrome",
            dateLabel: "2026-11-29 – 2026-11-30",
            notes: [
                "#100 Fix ChromeTopBar init redeclaration breaking IPA archive",
                "#101 Keep decrypt/sign console chrome inside safe area",
                "#102 Fix ambiguous IPADownloader.download breaking IPA archive",
                "#103 Remove Zara/choma; ship AirShare zsign only as uN",
                "#104 Sign like AirShare: single SignFolder pass by default",
                "#105 Fix signing sheet dismiss, Import P12, and Library actions",
                "#106 Decrypt search Browse cards + Apple detail with capped versions",
                "#107 Decrypt detail: X dismiss, black chrome, inline graph → Decrypt",
                "#108 Fix batch install, drop Settings credit, instant store detail",
                "#109 Two-tone tab chrome, drop sign preflight, decrypt opens console",
            ]
        ),
        Release(
            version: "1.2.0",
            title: "Install Log & activity feeds",
            dateLabel: "2026-11-29",
            notes: [
                "#89 Hide Sign sheet audit/warnings; rebrand to uNlicense / DELvEK.net",
                "#90 Audit Un sign install path after Zara; restore HTTPS itms manifests",
                "#91 Store update downloads use Library speed graph",
                "#92 Fix signing integrity: dual CD hashes + per-bundle entitlements",
                "#93 Powered by shows the device UnL license code",
                "#94 UnL credit footer on AppActionSheet, Settings, Telegram cards",
                "#95 Move Decrypt chrome phone icon left to center UNlicense title",
                "#96 Restyle Decrypted files list to match Decrypt job cards",
                "#98 Replace uN signer with AirShare zsign (rebranded)",
                "#99 Port AirShare Connection Controller for Native installs",
            ]
        ),
        Release(
            version: "1.1.0",
            title: "AppStoreCTL jailbreak decrypt",
            dateLabel: "2026-11-29",
            notes: [
                "#79 Library Decrypt opens full-screen log controller",
                "#80 Decrypt terminal: Export + Sign into signing sheet",
                "#81 Decrypt latest Store build + inject repo dylibs",
                "#82 Repo update+inject polish: diff, badges, picker, cancel, builds",
                "#83 Harden Un sequential signing for nested targets",
                "#84 Add AirShare Developer section + Capstone CFG to signing sheet",
                "#85 Densify decrypt timeline, full-screen sign terminal, Settings version row",
                "#86 Fix damaged APP.xcodeproj Capstone quotes (+ Sign chrome polish)",
                "#87 Fix Capstone/Developer Swift compile errors blocking archive",
                "#88 Fix repo dylib injectables, decrypt icon, and OTA install",
            ]
        ),
        Release(
            version: "1.0.0",
            title: "AirShare chrome pass",
            dateLabel: "2026-11-29",
            notes: [
                "#69 Rename signing package from Zsign/msign to uN",
                "#70 Decrypt tab: App Store search + history; unify top bars",
                "#71 Restyle Sign IPA to match AirShare SigningSheet",
                "#72 Restyle Decrypt progress to AirShare signing terminal",
                "#73 Replace Server Download bar with Library speed graph",
                "#74 Fix iOS build: exclude SystemExecV (system unavailable)",
                "#75 Fix IPADownloader finish() ByteProgress compile error",
                "#76 Clean Decrypt top bar into a single chrome row",
                "#77 Library/Signed chrome + AirShare theme palette",
                "#78 Signed list home, action sheet, UnL account dropdown",
            ]
        ),
        Release(
            version: "0.5.0",
            title: "Library & signed installs",
            dateLabel: "2026-11-29",
            notes: [
                "#60 Update sheet: icon, changelog, and install with certificate",
                "#61 Library long-press: Decrypted, Decrypt, Show Decrypt, Sign",
                "#62 Replace Search tab with Decrypt + AirShare capsule chrome",
                "#63 Match AirShare Settings floating glass header",
                "#64 Port AirShare Browse, signing sheet, and native ZipDelta install",
                "#65 Use full SignView options in AirShare signing sheet",
                "#66 Group UNlicense and AirShare options into dropdowns",
                "#67 Add Zara binary signing sources",
                "#68 Integrate Zara signing engine into Zsign",
            ]
        ),
        Release(
            version: "0.4.0",
            title: "Decrypt console & Store fetch",
            dateLabel: "2026-11-28",
            notes: [
                "#50 Customize Default + Floating; keep Tab Bar settings open",
                "#51 Mint UnL install fingerprint for sideload tracking & privileges",
                "#52 Fix IPA build: DownloadView SwiftUI.View vs Vapor.View",
                "#53 Replace Settings version footer with one-line UnL code row",
                "#54 Fix InstallLogView Section compile failure",
                "#56 Make floating dock and top bar the default tab chrome",
                "#55 Wire UnL role lookup to unlicense.cc license API",
                "#57 Add UnL license API source under Tools/",
                "#58 Show UnL operator role as red Administration",
                "#59 Float UnL footer and check updates via unlicense.cc API",
            ]
        ),
        Release(
            version: "0.3.0",
            title: "Signing pipeline & certificates",
            dateLabel: "2026-11-28",
            notes: [
                "#40 Replace icon changer with new UNlicense.cc editions",
                "#41 Keep App Store session intact for fetch/decrypt",
                "#42 Ohio icon, Settings top bar, updates feed, native Downloads install",
                "#43 Browse · Library · Signed · Settings + separate Search",
                "#44 Flat MSIGN chrome — no Liquid Glass",
                "#45 MSIGN tab icons — no floating Search button",
                "#46 Fix TabbarView Swift type-check timeout",
                "#47 Chart polish, frosted tabs, Sources → repo Browse",
                "#48 Fix Version History wrapping and sheet layout",
                "#49 Default docked tab bar + Floating Card pill; matching top bars",
            ]
        ),
        Release(
            version: "0.2.0",
            title: "Telegram delivery & sharp cards",
            dateLabel: "2026-11-28",
            notes: [
                "#30 Premium channel upload + bot forward for large IPAs",
                "#31 VPS IPA relay: Node teleproto + PM2 (AirShare-style login)",
                "#33 Downloads card footer actions + tab icon refresh",
                "#32 Accept private channel invite links for IPA drop channel",
                "#34 Clearer floating tab glass (no grey fill)",
                "#35 One dynamic Telegram sharp card (edit in place)",
                "#36 Telegram ready card + UNlicense progress card styling",
                "#37 DELvEK icon + name + app count on sharp card headers",
                "#38 Official DELvEK icon for sharp card headers",
                "#39 New UNlicense.cc primary app icon",
            ]
        ),
        Release(
            version: "3.8.9",
            title: "DELvEK crash + website decrypt train",
            dateLabel: "2026-12-12",
            notes: [
                "Marketing version 3.8.9 (build 389)",
                "Sign/decrypt zip-slice Data.subscript crash fixed",
                "delvek.bot worker sync, queue, branded IPA download names",
            ]
        ),
        Release(
            version: "3.8.8",
            title: "DELvEK FairPlay train",
            dateLabel: "2026-12-11",
            notes: [
                "Marketing version 3.8.8 (build 388) — matches PR #388",
                "DELvEK.Bot FairPlay initializer welcome + username license seal",
                "Checklist: User access licensed",
                "decrypt.team phone-worker CLI / web decrypt stack",
            ]
        ),
        Release(
            version: "0.1.0",
            title: "UNlicense rebrand & icons",
            dateLabel: "2026-11-28",
            notes: [
                "#20 Fix missing IDevice.o (clang stub + DerivedData cache v2)",
                "#21 Set UNlicense.cc propeller artwork as AppIcon",
                "#22 Add UNlicense dark propeller as alternate icon",
                "#23 Add GTA VI, Baby Oil, and Dateline alternate icons",
                "#24 Fix tunnel CFBundleIdentifier for archive validation",
                "#25 Brand UNlicense UI, English chart HUD, restructure Settings",
                "#26 Fix IDevice header install on XCFramework cache hit",
                "#27 Add UNlicense Telegram sharp cards and clearer bot errors",
                "#28 Silent App Store re-login before each fetch/decrypt",
                "#29 VPS IPA relay for Telegram oversized downloads",
            ]
        ),
        Release(
            version: "0.0.2",
            title: "Full-screen shell & native install",
            dateLabel: "2026-11-27",
            notes: [
                "#11 Link Vendor AppleAuth / ZIPFoundation / local GRDB",
                "#12 Telegram phone worker for fetch + decrypt",
                "#10 Send IPA builds to Telegram for phone install",
                "#13 Fix build: align APIs with restored upstream modules",
                "#14 Fix Build IPA workflow aborting with zero jobs",
                "#15 Fix letterboxing + embed APPDeviceTunnel",
                "#16 Native installs like AppAssassin (IDeviceKit + DeviceInstallationManager)",
                "#17 Fix AppleAuth/IDevice module.modulemap archive collision",
                "#18 Fix IDevice import via clang module (no XCFramework modulemap clash)",
                "#19 Rebrand to UNlicense (cc.unlicense.app)",
            ]
        ),
        Release(
            version: "0.0.1",
            title: "Project foundation & CI",
            dateLabel: "2026-11-27",
            notes: [
                "#1 Move project from nested APP/ to repository root",
                "#2 Translate README and source comments/strings to English",
                "#3 Fix IPA CI so unsigned APP.ipa can build",
                "#4 Start native install support (OTA / Native switch)",
                "#5 Full-screen UI (AppAssassin-style presentation)",
                "#6 Make entire app view full screen (Assassin-style root)",
                "#7 Fix TabBarStyleManager init compile error",
                "#8 Restore missing files from upstream pxx917144686/APP",
                "#9 Fix duplicate IslandActivityTypes build failure",
            ]
        ),
    ]

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? releases.first?.version ?? "0"
    }
}

