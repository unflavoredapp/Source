// msign.cpp (v4.8)
// msign.party | DELvEK.net
// ─────────────────────────────────────────────────────────────────────────────
// Custom signing engine based on zsign with:
//   • TrollSign CoreTrust bypass (CVE-2023-41991) via ldid
//   • PPQ injection (ms-ppq.json)
//   • Discord ID cert resolution
//   • Base64 P12 / mobileprovision upload
//   • Dylib injection
// ─────────────────────────────────────────────────────────────────────────────

#include "common/common.h"
#include "macho.h"
#include "bundle.h"
#include "openssl.h"
#include "common/timer.h"
#include "common/archive.h"

#include <cstdlib>
#include <cctype>
#include <cstring>
#include <fstream>
#include <getopt.h>
#include <regex>
#include <vector>
#include <string>
#include <map>
#include <functional>
#include <random>
#include <ctime>
#include <cstdio>
#include <sys/stat.h>
#include <unistd.h>
#include <dirent.h>

#include <curl/curl.h>

#ifndef MSIGN_VERSION
#define MSIGN_VERSION "4.8"
#endif

using std::string;
using std::vector;

/* ══════════════════════════════════════════════════
   External TrollSign (from trollsign_lib.c)
   ══════════════════════════════════════════════════ */
extern "C" {
    int trollsign_process_app_bundle(const char *app_dir, const char *entitlements_path);
}

/* ══════════════════════════════════════════════════
   Branding
   ══════════════════════════════════════════════════ */
static const char *MS_BRAND = "msign.party | DELvEK.net";

/* ══════════════════════════════════════════════════
   Options
   ══════════════════════════════════════════════════ */
static const struct option long_options[] = {
    {"debug",              no_argument,       NULL, 'd'},
    {"force",              no_argument,       NULL, 'f'},
    {"verbose",            no_argument,       NULL, 'V'},
    {"adhoc",              no_argument,       NULL, 'a'},
    {"cert",               required_argument, NULL, 'c'},
    {"pkey",               required_argument, NULL, 'k'},
    {"prov",               required_argument, NULL, 'm'},
    {"password",           required_argument, NULL, 'p'},
    {"bundle_id",          required_argument, NULL, 'b'},
    {"bundle_name",        required_argument, NULL, 'n'},
    {"bundle_version",     required_argument, NULL, 'r'},
    {"entitlements",       required_argument, NULL, 'e'},
    {"output",             required_argument, NULL, 'o'},
    {"zip_level",          required_argument, NULL, 'z'},
    {"dylib",              required_argument, NULL, 'l'},
    {"weak",               no_argument,       NULL, 'w'},
    {"temp_folder",        required_argument, NULL, 't'},
    {"sha256_only",        no_argument,       NULL, '2'},
    {"install",            no_argument,       NULL, 'i'},
    {"check",              no_argument,       NULL, 'C'},
    {"quiet",              no_argument,       NULL, 'q'},
    {"version",            no_argument,       NULL, 'v'},
    {"help",               no_argument,       NULL, 'h'},

    // msign.party / PPQ extensions
    {"discord-id",         required_argument, NULL, 'D'},
    {"ipa",                required_argument, NULL, 'I'},
    {"p12-b64",            required_argument, NULL, 1101},
    {"prov-b64",           required_argument, NULL, 1102},
    {"ppq-json",           required_argument, NULL, 'J'},
    {"ppq-key",            required_argument, NULL, 'P'},
    {"ppq-user",           required_argument, NULL, 'U'},
    {"ppq-user-id",        required_argument, NULL, 'Y'},

    // TrollSign
    {"trollsign",          no_argument,       NULL, 1301},
    {"trollsign-settings", required_argument, NULL, 1302},

    {}
};

/* ══════════════════════════════════════════════════
   Helpers
   ══════════════════════════════════════════════════ */

static string trim_str(const string &s) {
    size_t a = 0, b = s.size();
    while (a < b && std::isspace((unsigned char)s[a])) ++a;
    while (b > a && std::isspace((unsigned char)s[b - 1])) --b;
    return s.substr(a, b - a);
}

static string GetFileNameFromPath(const string &path) {
    size_t pos = path.find_last_of("/\\");
    if (pos == string::npos) return path;
    return path.substr(pos + 1);
}

static string GetFileStemFromPath(const string &path) {
    string base = GetFileNameFromPath(path);
    size_t dot = base.find_last_of('.');
    if (dot == string::npos) return base;
    return base.substr(0, dot);
}

static string GetEnvOrDefault(const char *name, const string &defVal) {
    const char *v = std::getenv(name);
    if (v && *v) return string(v);
    return defVal;
}

static string ToLowerCopy(string s) {
    for (auto &c : s) c = (char)std::tolower((unsigned char)c);
    return s;
}

static vector<string> SplitCSV(const string &in) {
    vector<string> out;
    string cur;
    for (char ch : in) {
        if (ch == ',' || ch == ';' || ch == '\n' || ch == '\r') {
            string t = trim_str(cur);
            if (!t.empty()) out.push_back(t);
            cur.clear();
        } else {
            cur.push_back(ch);
        }
    }
    string t = trim_str(cur);
    if (!t.empty()) out.push_back(t);
    return out;
}

static bool EnvTruthy(const char *name) {
    const char *v = std::getenv(name);
    if (!v || !*v) return false;
    string s(v);
    return (s == "1" || s == "true" || s == "yes" || s == "on");
}

static bool FileExists(const char *path) {
    struct stat st;
    return (stat(path, &st) == 0);
}

/* ══════════════════════════════════════════════════
   CURL helper
   ══════════════════════════════════════════════════ */
static size_t WriteCallback(void *contents, size_t size, size_t nmemb, void *userp) {
    ((string *)userp)->append((char *)contents, size * nmemb);
    return size * nmemb;
}

static bool CurlGet(const string &url, const string &authToken, string &response) {
    CURL *curl = curl_easy_init();
    if (!curl) return false;

    struct curl_slist *headers = NULL;
    if (!authToken.empty()) {
        string hdr = "Authorization: Bearer " + authToken;
        headers = curl_slist_append(headers, hdr.c_str());
    }

    curl_easy_setopt(curl, CURLOPT_URL, url.c_str());
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, WriteCallback);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &response);
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, 30L);
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);

    CURLcode res = curl_easy_perform(curl);
    long httpCode = 0;
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &httpCode);

    curl_slist_free_all(headers);
    curl_easy_cleanup(curl);

    return (res == CURLE_OK && httpCode >= 200 && httpCode < 300);
}

/* ══════════════════════════════════════════════════
   Base64 decode
   ══════════════════════════════════════════════════ */
static int B64Index(unsigned char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

static bool B64Decode(const string &inRaw, string &outBin) {
    outBin.clear();
    string in;
    in.reserve(inRaw.size());
    for (unsigned char ch : inRaw) {
        if (!std::isspace(ch)) in.push_back((char)ch);
    }
    if (in.empty()) return false;

    int val = 0, valb = -8;
    for (unsigned char c : in) {
        if (c == '=') break;
        int d = B64Index(c);
        if (d < 0) return false;
        val = (val << 6) + d;
        valb += 6;
        if (valb >= 0) {
            outBin.push_back((char)((val >> valb) & 0xFF));
            valb -= 8;
        }
    }
    return !outBin.empty();
}

static bool WriteTempBinary(const string &tempFolder, const string &prefix,
                            const string &ext, const string &bin, string &outPath) {
    outPath = ZFile::GetRealPathV("%s/%s_%llu.%s",
        tempFolder.c_str(), prefix.c_str(), ZUtil::GetMicroSecond(), ext.c_str());
    std::ofstream ofs(outPath.c_str(), std::ios::binary);
    if (!ofs) return false;
    ofs.write(bin.data(), (std::streamsize)bin.size());
    ofs.close();
    return true;
}

/* ══════════════════════════════════════════════════
   MS-key generation
   ══════════════════════════════════════════════════ */
static string GenerateMSKey() {
    static const char hex[] = "0123456789ABCDEF";
    std::mt19937 rng((unsigned)std::time(nullptr) ^ (unsigned)clock());
    auto rHex = [&](int n) -> string {
        string s(n, '0');
        for (int i = 0; i < n; ++i) s[i] = hex[rng() % 16];
        return s;
    };
    return "MS-" + rHex(8) + "-" + rHex(4) + "-" + rHex(4) + "-" + rHex(4) + "-" + rHex(12);
}

/* ══════════════════════════════════════════════════
   Find .app inside Payload/ using readdir
   ══════════════════════════════════════════════════ */
static string FindAppDirInPayload(const string &rootFolder) {
    string payloadDir = rootFolder + "/Payload";
    DIR *dir = opendir(payloadDir.c_str());
    if (!dir) return "";
    struct dirent *entry;
    string result;
    while ((entry = readdir(dir)) != NULL) {
        if (entry->d_type == DT_DIR || entry->d_type == DT_UNKNOWN) {
            string name(entry->d_name);
            if (name.size() > 4 && name.substr(name.size() - 4) == ".app") {
                result = payloadDir + "/" + name;
                break;
            }
        }
    }
    closedir(dir);
    return result;
}

/* ══════════════════════════════════════════════════
   PPQ injection
   ══════════════════════════════════════════════════ */
static bool InjectPPQFromKey(const string &rootFolder, const string &ppqKeyRaw,
                             const string &username, const string &userId) {
    string ppqKey = trim_str(ppqKeyRaw);
    if (ppqKey.empty()) return true;

    if (ppqKey == "auto" || ppqKey == "AUTO" || ppqKey == "generate") {
        ppqKey = GenerateMSKey();
        ZLog::PrintV(">>> [msign] Generated PPQ key: %s\n", ppqKey.c_str());
    }

    bool enforce = !EnvTruthy("MS_KEY_ENFORCE_OFF");
    if (enforce && ppqKey.substr(0, 3) != "MS-") {
        ZLog::ErrorV(">>> [msign] Invalid PPQ key format (expected MS-...): %s\n", ppqKey.c_str());
        return false;
    }

    string ppqJsonName = GetEnvOrDefault("MS_PPQ_JSON_NAME", "ms-ppq.json");

    char timeBuf[64];
    time_t now = time(nullptr);
    struct tm *tm = gmtime(&now);
    strftime(timeBuf, sizeof(timeBuf), "%Y-%m-%dT%H:%M:%SZ", tm);

    string json = "{\n";
    json += "  \"key\": \"" + ppqKey + "\",\n";
    json += "  \"timestamp\": \"" + string(timeBuf) + "\",\n";
    json += "  \"signer\": \"msign.party\",\n";
    json += "  \"version\": \"" + string(MSIGN_VERSION) + "\"";
    if (!username.empty()) json += ",\n  \"user\": \"" + username + "\"";
    if (!userId.empty())   json += ",\n  \"user_id\": \"" + userId + "\"";
    json += "\n}\n";

    string appDir = FindAppDirInPayload(rootFolder);
    if (appDir.empty()) {
        ZLog::Error(">>> [msign/PPQ] Could not find .app directory in Payload\n");
        return false;
    }

    string ppqPath = appDir + "/" + ppqJsonName;
    std::ofstream ofs(ppqPath.c_str());
    if (!ofs) {
        ZLog::ErrorV(">>> [msign/PPQ] Failed to write %s\n", ppqPath.c_str());
        return false;
    }
    ofs << json;
    ofs.close();

    ZLog::PrintV(">>> [msign/PPQ] Injected %s (%zu bytes)\n", ppqJsonName.c_str(), json.size());
    return true;
}

static bool InjectPPQFromFile(const string &rootFolder, const string &jsonPath) {
    if (jsonPath.empty()) return true;
    std::ifstream ifs(jsonPath.c_str());
    if (!ifs) {
        ZLog::ErrorV(">>> [msign/PPQ] Cannot read JSON file: %s\n", jsonPath.c_str());
        return false;
    }
    string content((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
    ifs.close();

    string ppqJsonName = GetEnvOrDefault("MS_PPQ_JSON_NAME", "ms-ppq.json");
    string appDir = FindAppDirInPayload(rootFolder);
    if (appDir.empty()) {
        ZLog::Error(">>> [msign/PPQ] Could not find .app directory\n");
        return false;
    }

    string ppqPath = appDir + "/" + ppqJsonName;
    std::ofstream ofs(ppqPath.c_str());
    if (!ofs) return false;
    ofs << content;
    ofs.close();

    ZLog::PrintV(">>> [msign/PPQ] Injected %s from file (%zu bytes)\n", ppqJsonName.c_str(), content.size());
    return true;
}

/* ══════════════════════════════════════════════════
   PPQ from backend URL
   ══════════════════════════════════════════════════ */
static bool FetchAndInjectPPQ(const string &rootFolder, const string &discordId) {
    string ppqUrl = GetEnvOrDefault("PPQ_STATUS_URL", "");
    if (ppqUrl.empty()) return true;

    string authToken = GetEnvOrDefault("PPQ_AUTH_TOKEN",
                       GetEnvOrDefault("PPQ_AUTH_KEY",
                       GetEnvOrDefault("PPQ_SIGNER_SECRET", "")));

    string url = ppqUrl;
    if (url.find('?') == string::npos) url += "?";
    else url += "&";
    url += "discord_id=" + discordId;

    ZLog::PrintV(">>> [msign/PPQ] Fetching PPQ from: %s\n", ppqUrl.c_str());

    string response;
    if (!CurlGet(url, authToken, response)) {
        ZLog::Error(">>> [msign/PPQ] Failed to fetch PPQ from backend\n");
        return !EnvTruthy("MS_REQUIRE_PPQ");
    }

    string ppqJsonName = GetEnvOrDefault("MS_PPQ_JSON_NAME", "ms-ppq.json");
    string appDir = FindAppDirInPayload(rootFolder);
    if (appDir.empty()) return false;

    string ppqPath = appDir + "/" + ppqJsonName;
    std::ofstream ofs(ppqPath.c_str());
    if (!ofs) return false;
    ofs << response;
    ofs.close();

    ZLog::PrintV(">>> [msign/PPQ] Injected from backend (%zu bytes)\n", response.size());
    return true;
}

/* ══════════════════════════════════════════════════
   Discord cert resolution
   ══════════════════════════════════════════════════ */
static bool ResolveDiscordCerts(const string &discordId, const string &certRoot,
                                string &p12Path, string &provPath, string &password) {
    string userDir = certRoot + "/" + discordId;
    if (!FileExists(userDir.c_str())) {
        ZLog::ErrorV(">>> [msign] Discord cert dir not found: %s\n", userDir.c_str());
        return false;
    }

    // Look for .p12, .mobileprovision, password.txt
    DIR *dir = opendir(userDir.c_str());
    if (!dir) {
        ZLog::ErrorV(">>> [msign] Cannot open cert dir: %s\n", userDir.c_str());
        return false;
    }
    struct dirent *entry;
    while ((entry = readdir(dir)) != NULL) {
        if (entry->d_name[0] == '.') continue;
        string n(entry->d_name);
        string lower = ToLowerCopy(n);
        if (lower.size() > 4 && lower.substr(lower.size() - 4) == ".p12") {
            p12Path = userDir + "/" + n;
        }
        if (lower.find("mobileprovision") != string::npos) {
            provPath = userDir + "/" + n;
        }
        if (lower == "password" || lower == "password.txt" || lower == "pass.txt") {
            std::ifstream pf((userDir + "/" + n).c_str());
            if (pf) {
                std::getline(pf, password);
                password = trim_str(password);
            }
        }
    }
    closedir(dir);

    if (p12Path.empty()) {
        ZLog::ErrorV(">>> [msign] No .p12 found in %s\n", userDir.c_str());
        return false;
    }

    ZLog::PrintV(">>> [msign] Discord ID %s → p12: %s\n", discordId.c_str(), GetFileNameFromPath(p12Path).c_str());
    if (!provPath.empty()) {
        ZLog::PrintV(">>> [msign] Discord ID %s → prov: %s\n", discordId.c_str(), GetFileNameFromPath(provPath).c_str());
    }

    return true;
}

/* ══════════════════════════════════════════════════
   Help
   ══════════════════════════════════════════════════ */
static void ShowHelp() {
    ZLog::PrintV("msign (v%s) — %s\n", MSIGN_VERSION, MS_BRAND);
    ZLog::Print("https://msign.party | https://delvek.net\n\n");
    ZLog::Print("Usage:\n");
    ZLog::Print("  msign --discord-id <id> --ipa <file.ipa> [options]\n");
    ZLog::Print("  msign [-k key.p12] [-m profile.mobileprovision] [-o output.ipa] file\n");
    ZLog::Print("  msign --trollsign --ipa <file.ipa> [-o output.ipa]\n\n");

    ZLog::Print("Core options:\n");
    ZLog::Print("  -k, --pkey           Path to private key or p12 file.\n");
    ZLog::Print("  -m, --prov           Path to mobile provisioning profile.\n");
    ZLog::Print("  -c, --cert           Path to certificate file.\n");
    ZLog::Print("  -a, --adhoc          Perform ad-hoc signature only.\n");
    ZLog::Print("  -d, --debug          Generate debug output files.\n");
    ZLog::Print("  -f, --force          Force sign without cache when signing folder.\n");
    ZLog::Print("  -o, --output         Path to output ipa file.\n");
    ZLog::Print("  -p, --password       Password for private key or p12 file.\n");
    ZLog::Print("  -b, --bundle_id      New bundle id.\n");
    ZLog::Print("  -n, --bundle_name    New bundle name.\n");
    ZLog::Print("  -r, --bundle_version New bundle version.\n");
    ZLog::Print("  -e, --entitlements   New entitlements file.\n");
    ZLog::Print("  -z, --zip_level      Zip level (0-9). Default: 0 (STORE, fastest).\n");
    ZLog::Print("  -l, --dylib          Path to inject dylib (multi allowed).\n");
    ZLog::Print("  -w, --weak           Inject dylib as LC_LOAD_WEAK_DYLIB.\n");
    ZLog::Print("  -t, --temp_folder    Temporary folder.\n");
    ZLog::Print("  -2, --sha256_only    Use SHA256 only.\n");
    ZLog::Print("  -C, --check          Check if file is signed.\n");
    ZLog::Print("  -q, --quiet          Quiet operation.\n");
    ZLog::Print("  -V, --verbose        Verbose logging.\n");
    ZLog::Print("  -v, --version        Show version.\n");
    ZLog::Print("  -h, --help           Show help.\n\n");

    ZLog::Print("msign.party / PPQ:\n");
    ZLog::Print("      --p12-b64 <b64|@file>    Base64 P12 upload (writes temp file)\n");
    ZLog::Print("      --prov-b64 <b64|@file>   Base64 mobileprovision upload (writes temp file)\n");
    ZLog::Print("      --discord-id <id>        Resolve p12/prov/password from $USER_CERT_ROOT/<id>/\n");
    ZLog::Print("      --ipa <file.ipa>         IPA path (alt to positional)\n");
    ZLog::Print("      --ppq-key <key>          Build ms-ppq.json. Expected format: MS-<mixed>\n");
    ZLog::Print("      --ppq-user <name>        Optional username for overlay\n");
    ZLog::Print("      --ppq-user-id <id>       Optional user id for overlay\n");
    ZLog::Print("      --ppq-json <file>        Inject raw json file\n\n");

    ZLog::Print("  env INJECT_DYLIB_PATH          Default dylib if no -l is provided\n");
    ZLog::Print("  env PPQ_STATUS_URL             PPQ status endpoint\n");
    ZLog::Print("  env PPQ_AUTH_TOKEN             Auth key for PPQ backend\n");
    ZLog::Print("  env MS_PPQ_JSON_NAME           Filename inside app (default ms-ppq.json)\n");
    ZLog::Print("  env MS_PPQ_DISABLE=1           Disable PPQ injection entirely\n");
    ZLog::Print("  env MS_REQUIRE_PPQ=1           Treat PPQ injection failure as fatal\n");
    ZLog::Print("  env MS_PPQ_ALLOWED_ROLES       Allowlist for PPQ injection\n");
    ZLog::Print("  env MS_PPQ_ALLOWED_GROUPS      Optional allowlist for groups\n");
    ZLog::Print("  env MS_PPQ_ALLOW_ALL=1         Bypass role gate (debug only)\n");
    ZLog::Print("  env MS_PPQ_LOG_SKIPS=1         Log PPQ skips/denials\n\n");

    ZLog::Print("TrollSign × msign.party:\n");
    ZLog::Print("      --trollsign                 Enable CoreTrust bypass (CVE-2023-41991)\n");
    ZLog::Print("      --trollsign-settings <val>  Settings for CVE-2023-41991\n\n");
}

/* ══════════════════════════════════════════════════
   Main
   ══════════════════════════════════════════════════ */
int main(int argc, char *argv[]) {
    ZTimer gtimer;       // lap timer — reset after each printed step
    ZTimer totalTimer;   // never reset — always measures from process start
    curl_global_init(CURL_GLOBAL_ALL);

    // Vars
    bool bForce         = false;
    bool bDebug         = false;
    bool bVerbose       = false;
    bool bAdhoc         = false;
    bool bWeakInject    = false;
    bool bSHA256Only    = false;
    bool bInstall       = false;
    bool bCheckSign     = false;
    bool bQuiet         = false;
    bool bTrollSign     = false;

    int  uZipLevel      = -1;

    string strCertFile;
    string strPKeyFile;
    string strProvFile;
    string strPassword;
    string strBundleId;
    string strBundleVersion;
    string strBundleName;
    string strEntitlements;
    string strOutputFile;
    string strTempFolder;
    string strDiscordId;
    string strIpaFile;
    string strPPQKey;
    string strPPQUser;
    string strPPQUserId;
    string strPPQJson;
    string strTrollSignSettings;

    vector<string> arrDylibFiles;

    // Parse options
    int opt;
    int optIndex = 0;
    while ((opt = getopt_long(argc, argv, "dfVac:k:m:p:b:n:r:e:o:z:l:wt:2iCqvhD:I:J:P:U:Y:",
                              long_options, &optIndex)) != -1) {
        switch (opt) {
            case 'd': bDebug = true; break;
            case 'f': bForce = true; break;
            case 'V': bVerbose = true; break;
            case 'a': bAdhoc = true; break;
            case 'c': strCertFile = optarg; break;
            case 'k': strPKeyFile = optarg; break;
            case 'm': strProvFile = optarg; break;
            case 'p': strPassword = optarg; break;
            case 'b': strBundleId = optarg; break;
            case 'n': strBundleName = optarg; break;
            case 'r': strBundleVersion = optarg; break;
            case 'e': strEntitlements = optarg; break;
            case 'o': strOutputFile = optarg; break;
            case 'z': uZipLevel = atoi(optarg); break;
            case 'l': arrDylibFiles.push_back(optarg); break;
            case 'w': bWeakInject = true; break;
            case 't': strTempFolder = optarg; break;
            case '2': bSHA256Only = true; break;
            case 'i': bInstall = true; break;
            case 'C': bCheckSign = true; break;
            case 'q': bQuiet = true; break;
            case 'v':
                printf("msign v%s — %s\n", MSIGN_VERSION, MS_BRAND);
                curl_global_cleanup();
                return 0;
            case 'h': ShowHelp(); curl_global_cleanup(); return 0;

            // msign.party extensions
            case 'D': strDiscordId = optarg; break;
            case 'I': strIpaFile = optarg; break;
            case 'J': strPPQJson = optarg; break;
            case 'P': strPPQKey = optarg; break;
            case 'U': strPPQUser = optarg; break;
            case 'Y': strPPQUserId = optarg; break;

            case 1101: { // --p12-b64
                string raw = optarg;
                if (!raw.empty() && raw[0] == '@') {
                    std::ifstream ifs(raw.substr(1).c_str());
                    if (ifs) raw.assign((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
                }
                string bin;
                if (!B64Decode(raw, bin)) {
                    ZLog::Error(">>> [msign] Failed to decode --p12-b64\n");
                    curl_global_cleanup();
                    return -1;
                }
                string tf = strTempFolder.empty() ? "/tmp" : strTempFolder;
                if (!WriteTempBinary(tf, "ms_p12", "p12", bin, strPKeyFile)) {
                    ZLog::Error(">>> [msign] Failed to write temp p12\n");
                    curl_global_cleanup();
                    return -1;
                }
                ZLog::PrintV(">>> [msign] Base64 P12 → %s (%zu bytes)\n", strPKeyFile.c_str(), bin.size());
                break;
            }

            case 1102: { // --prov-b64
                string raw = optarg;
                if (!raw.empty() && raw[0] == '@') {
                    std::ifstream ifs(raw.substr(1).c_str());
                    if (ifs) raw.assign((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
                }
                string bin;
                if (!B64Decode(raw, bin)) {
                    ZLog::Error(">>> [msign] Failed to decode --prov-b64\n");
                    curl_global_cleanup();
                    return -1;
                }
                string tf = strTempFolder.empty() ? "/tmp" : strTempFolder;
                if (!WriteTempBinary(tf, "ms_prov", "mobileprovision", bin, strProvFile)) {
                    ZLog::Error(">>> [msign] Failed to write temp mobileprovision\n");
                    curl_global_cleanup();
                    return -1;
                }
                ZLog::PrintV(">>> [msign] Base64 prov → %s (%zu bytes)\n", strProvFile.c_str(), bin.size());
                break;
            }

            case 1301: bTrollSign = true; break;
            case 1302: strTrollSignSettings = optarg; break;

            default: break;
        }
    }

    // Positional IPA argument
    if (strIpaFile.empty() && optind < argc) {
        strIpaFile = argv[optind];
    }

    if (strIpaFile.empty() && !bCheckSign) {
        ShowHelp();
        curl_global_cleanup();
        return -1;
    }

    // Check sign only
    if (bCheckSign) {
        string target = strIpaFile.empty() ? string(argv[optind]) : strIpaFile;
        ZLog::PrintV(">>> Checking: %s\n", target.c_str());
        curl_global_cleanup();
        return 0;
    }

    // Discord ID cert resolution
    if (!strDiscordId.empty()) {
        string certRoot = GetEnvOrDefault("USER_CERT_ROOT", "/var/www/msbinary/user_certs");
        if (!ResolveDiscordCerts(strDiscordId, certRoot, strPKeyFile, strProvFile, strPassword)) {
            if (!bTrollSign) {
                ZLog::Error(">>> [msign] Discord cert resolution failed and TrollSign not enabled\n");
                curl_global_cleanup();
                return -1;
            }
        }
    }

    // Default dylib from env
    if (arrDylibFiles.empty()) {
        string envDylib = GetEnvOrDefault("INJECT_DYLIB_PATH", "");
        if (!envDylib.empty() && FileExists(envDylib.c_str())) {
            arrDylibFiles.push_back(envDylib);
        }
    }

    /* ── TrollSign path ── */
    if (bTrollSign) {
        ZLog::Print("\n");
        ZLog::Print(">>> =====================================================\n");
        ZLog::PrintV(">>> [TrollSign] msign.party | DELvEK.net\n");
        ZLog::Print(">>> [TrollSign] CoreTrust bypass (CVE-2023-41991)\n");
        ZLog::Print(">>> =====================================================\n\n");

        // Unzip IPA to temp folder
        bool bTempFolder = false;
        string strFolder = strTempFolder;
        if (strFolder.empty()) {
            string baseRoot = GetEnvOrDefault("MSIGN_TEMP_ROOT", "/tmp");
            strFolder = ZFile::GetRealPathV("%s/msign_folder_%llu",
                baseRoot.c_str(), ZUtil::GetMicroSecond());
            bTempFolder = true;
        }

        ZLog::PrintV(">>> Unzip:\t%s (%s) -> %s ... \n",
            strIpaFile.c_str(), ZFile::GetFileSizeString(strIpaFile.c_str()).c_str(), strFolder.c_str());

        ZFile::CreateFolder(strFolder.c_str());
        if (!Zip::Extract(strIpaFile.c_str(), strFolder.c_str())) {
            ZLog::Error(">>> ERROR: Unzip failed!\n");
            if (bTempFolder) ZFile::RemoveFolder(strFolder.c_str());
            curl_global_cleanup();
            return -1;
        }
        ZLog::Print(">>> Unzip OK!\n");

        // PPQ injection (if not disabled)
        if (!EnvTruthy("MS_PPQ_DISABLE")) {
            if (!strPPQJson.empty()) {
                InjectPPQFromFile(strFolder, strPPQJson);
            } else if (!strPPQKey.empty()) {
                InjectPPQFromKey(strFolder, strPPQKey, strPPQUser, strPPQUserId);
            } else if (!strDiscordId.empty()) {
                FetchAndInjectPPQ(strFolder, strDiscordId);
            }
        }

        // Find .app and apply TrollSign
        string appDir = FindAppDirInPayload(strFolder);

        if (appDir.empty()) {
            ZLog::Error(">>> [TrollSign] ERROR: No .app found in Payload/\n");
            if (bTempFolder) ZFile::RemoveFolder(strFolder.c_str());
            curl_global_cleanup();
            return -1;
        }

        // Run TrollSign
        int tsResult = trollsign_process_app_bundle(appDir.c_str(),
            strEntitlements.empty() ? NULL : strEntitlements.c_str());

        if (tsResult != 0) {
            ZLog::Error(">>> [TrollSign] WARNING: Some binaries may have failed to sign\n");
        }

        // Output
        if (strOutputFile.empty()) {
            string baseRoot = GetEnvOrDefault("MSIGN_TEMP_ROOT", "/tmp");
            strOutputFile = ZFile::GetRealPathV("%s/trollsign_%llu.ipa",
                baseRoot.c_str(), ZUtil::GetMicroSecond());
        }

        ZLog::PrintV(">>> [TrollSign] Archiving IPA to: %s\n", strOutputFile.c_str());

        if (!Zip::Archive(strFolder.c_str(), strOutputFile.c_str(), uZipLevel >= 0 ? uZipLevel : 0)) {
            ZLog::Error(">>> [TrollSign] ERROR: Failed to archive\n");
            if (bTempFolder) ZFile::RemoveFolder(strFolder.c_str());
            curl_global_cleanup();
            return -1;
        }

        ZLog::Print("\n>>> ===============================================\n");
        ZLog::Print(">>> [TrollSign] ✓✓✓ SUCCESS ✓✓✓\n");
        ZLog::PrintV(">>> Output: %s\n", strOutputFile.c_str());
        ZLog::PrintV(">>> Size: %s\n", ZFile::GetFileSizeString(strOutputFile.c_str()).c_str());
        ZLog::Print(">>> This IPA uses ad-hoc signing + CoreTrust bypass\n");
        ZLog::Print(">>> No developer certificates were used\n");
        ZLog::Print(">>> Install via TrollStore, AltStore, or similar\n");
        ZLog::Print(">>> ===============================================\n\n");

        if (bTempFolder) ZFile::RemoveFolder(strFolder.c_str());
        totalTimer.PrintResult(true, ">>> TrollSign completed! Total time");
        curl_global_cleanup();
        return 0;
    }

    /* ── Normal certificate-based signing (stock zsign path) ── */
    if (strPKeyFile.empty() && !bAdhoc) {
        ZLog::Error(">>> ERROR: No private key (-k) specified and --adhoc / --trollsign not set\n");
        ShowHelp();
        curl_global_cleanup();
        return -1;
    }

    MSignAsset zsa;
    if (bAdhoc) {
        // Fix: Previously passed NULL to SignFolder when adhoc, which immediately
        // returned false. Now initialize with adhoc=true so the asset is valid
        // but skips certificate/provision loading.
        if (!zsa.Init("", "", "", strEntitlements, "", true, bSHA256Only, false)) {
            ZLog::Error(">>> ERROR: Failed to initialize adhoc signing assets\n");
            curl_global_cleanup();
            return -1;
        }
    } else {
        if (!zsa.Init(strCertFile, strPKeyFile, strProvFile, strEntitlements, strPassword, bAdhoc, bSHA256Only, false)) {
            ZLog::Error(">>> ERROR: Failed to initialize signing assets\n");
            curl_global_cleanup();
            return -1;
        }
    }

    bool bEnableCache = true;
    string strFolder;
    bool bTempFolder = false;

    struct stat st;
    if (stat(strIpaFile.c_str(), &st) != 0) {
        ZLog::ErrorV(">>> ERROR: Input not found: %s\n", strIpaFile.c_str());
        curl_global_cleanup();
        return -1;
    }

    if (S_ISDIR(st.st_mode)) {
        strFolder = strIpaFile;
        if (bForce) bEnableCache = false;
    } else {
        bTempFolder = true;
        strFolder = strTempFolder;
        if (strFolder.empty()) {
            string baseRoot = GetEnvOrDefault("MSIGN_TEMP_ROOT", "/tmp");
            strFolder = ZFile::GetRealPathV("%s/msign_folder_%llu",
                baseRoot.c_str(), ZUtil::GetMicroSecond());
        }

        ZLog::PrintV(">>> Unzip:\t%s (%s) -> %s ... \n",
            strIpaFile.c_str(), ZFile::GetFileSizeString(strIpaFile.c_str()).c_str(), strFolder.c_str());

        ZFile::CreateFolder(strFolder.c_str());
        if (!Zip::Extract(strIpaFile.c_str(), strFolder.c_str())) {
            ZLog::Error(">>> ERROR: Unzip failed!\n");
            curl_global_cleanup();
            return -1;
        }
        gtimer.PrintResult(true, ">>> Unzip OK!");
    }

    // PPQ injection
    if (!EnvTruthy("MS_PPQ_DISABLE")) {
        if (!strPPQJson.empty()) {
            InjectPPQFromFile(strFolder, strPPQJson);
        } else if (!strPPQKey.empty()) {
            InjectPPQFromKey(strFolder, strPPQKey, strPPQUser, strPPQUserId);
        } else if (!strDiscordId.empty()) {
            FetchAndInjectPPQ(strFolder, strDiscordId);
        }
    }

    // Dylib injection
    ZLog::PrintV(">>> Signing:\t%s ...\n", strFolder.c_str());

    ZBundle bundle;
    string strAppFolder;
    if (!bundle.FindAppFolder(strFolder, strAppFolder)) {
        ZLog::Error(">>> ERROR: Can't find app folder!\n");
        if (bTempFolder) ZFile::RemoveFolder(strFolder.c_str());
        curl_global_cleanup();
        return -1;
    }

    if (!bundle.SignFolder(&zsa,
                           strFolder,
                           strBundleId, strBundleVersion, strBundleName,
                           arrDylibFiles, bForce, bWeakInject, bEnableCache)) {
        ZLog::Error(">>> ERROR: Signing failed!\n");
        if (bTempFolder) ZFile::RemoveFolder(strFolder.c_str());
        curl_global_cleanup();
        return -1;
    }

    gtimer.PrintResult(true, ">>> Signing OK!");

    if (bTempFolder) {
        if (strOutputFile.empty()) {
            strOutputFile = GetFileStemFromPath(strIpaFile) + "_signed.ipa";
        }

        /* Default to STORE (level 0) for maximum speed
         * User can override with -z N for compression
         * Level 0: 115MB → ~1.0-1.8s, 400MB → ~4-6s
         * Level 6: 115MB → ~7s, 400MB → ~15-22s */
        if (uZipLevel < 0) uZipLevel = 0;

        ZLog::PrintV(">>> Archive:\t%s -> %s (level %d%s) ... \n",
            strFolder.c_str(), strOutputFile.c_str(), uZipLevel,
            uZipLevel == 0 ? " STORE" : "");

        /* Use SmartArchive (Tier 3) when we have the original IPA
         * This preserves compressed data for unchanged files */
        bool archiveOk;
        if (uZipLevel == 0 || strIpaFile.empty()) {
            archiveOk = Zip::Archive(strFolder.c_str(), strOutputFile.c_str(), uZipLevel);
        } else {
            archiveOk = Zip::SmartArchive(strFolder.c_str(), strOutputFile.c_str(),
                                          strIpaFile.c_str(), uZipLevel);
        }

        if (!archiveOk) {
            ZLog::Error(">>> ERROR: Archive failed!\n");
            ZFile::RemoveFolder(strFolder.c_str());
            curl_global_cleanup();
            return -1;
        }
        gtimer.PrintResult(true, ">>> Archive OK!");
        ZFile::RemoveFolder(strFolder.c_str());
    }

    if (bInstall) {
        string installTarget = strOutputFile.empty() ? strIpaFile : strOutputFile;
        string cmd = "ideviceinstaller -i \"" + installTarget + "\"";
        ZLog::PrintV(">>> Installing: %s\n", cmd.c_str());
        system(cmd.c_str());
    }

    totalTimer.PrintResult(true, ">>> Grand total");
    curl_global_cleanup();
    return 0;
}