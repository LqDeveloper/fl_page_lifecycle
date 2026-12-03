#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""安全与隐私方向的线索扫描，由 scan_package.py 在 --focus security / all 时调用。

和其他方向有三处本质不同，所以单独成文件：

1. **范围是整个 package 目录，不只 lib/**。密钥最常待的地方恰恰不在 lib：
   example/、test/ 里的夹具、.env、签名文件、AndroidManifest、Info.plist。
   而 `dart pub publish` 会把 example/ 和 test/ 一起发出去。
2. **注释和字符串是重点**，不能像别的规则那样先抹掉——密钥就写在字符串里，
   内网地址和同事的手机号就写在注释里。
3. **证据必须脱敏**。扫描输出会进入对话记录和日志，把密钥原样打出来等于
   再泄漏一次。所有敏感值只保留头尾几个字符，中间用 *** 代替。

输出的仍然是线索不是结论：正则分不清「真密钥」和「文档里的示例」，也看不出
一个 token 是否已经吊销。每条都要打开原文确认。
"""

import math
import os
import re
import subprocess

# ---------------------------------------------------------------- 范围

SKIP_DIRS = {
    '.git', '.dart_tool', 'build', '.idea', '.gradle', 'Pods', 'node_modules',
    '.symlinks', 'ephemeral', '.fvm', '.pub-cache', '.pub', 'DerivedData',
    # 助手自己的技能目录：里面的检查清单会举密钥格式的例子，扫它只会自己报自己
    '.claude', '.cursor', '.windsurf',
}
TEXT_EXT = {
    '.dart', '.yaml', '.yml', '.json', '.xml', '.plist', '.gradle', '.kts', '.properties',
    '.kt', '.java', '.swift', '.m', '.mm', '.h', '.md', '.txt', '.sh', '.env', '.html',
    '.js', '.ts', '.cfg', '.conf', '.ini', '.toml', '.xcconfig', '.entitlements', '.pbxproj',
}
MAX_BYTES = 800 * 1024

# 文件名本身就说明问题的那些：不看内容，存在即线索
SENSITIVE_FILES = [
    (re.compile(r'(^|/)\.env(\.[\w.-]+)?$'), '环境变量文件，通常装着密钥'),
    (re.compile(r'\.(jks|keystore)$'), 'Android 签名密钥库'),
    (re.compile(r'(^|/)key\.properties$'), 'Android 签名口令'),
    (re.compile(r'\.(p12|pfx|mobileprovision|cer|p8)$'), '证书 / 描述文件 / APNs 密钥'),
    (re.compile(r'\.(pem|key)$'), '私钥 / 证书'),
    (re.compile(r'(^|/)id_(rsa|dsa|ecdsa|ed25519)$'), 'SSH 私钥'),
    (re.compile(r'(^|/)google-services\.json$'), 'Firebase Android 配置（含 API key）'),
    (re.compile(r'(^|/)GoogleService-Info\.plist$'), 'Firebase iOS 配置（含 API key）'),
    (re.compile(r'(^|/)(service[-_]?account|credentials?|secrets?)[\w.-]*\.(json|ya?ml)$', re.I),
     '服务账号 / 凭据文件'),
    (re.compile(r'(^|/)\.(npmrc|netrc|pypirc)$'), '包管理器凭据'),
    (re.compile(r'(^|/)local\.properties$'), '本机 SDK 路径（泄漏开发者用户名）'),
]

# ---------------------------------------------------------------- 密钥

# 高置信度：格式本身就是指纹，几乎不会误报
PROVIDER_SECRETS = [
    ('私钥', re.compile(r'-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP |ENCRYPTED )?PRIVATE KEY')),
    ('AWS Access Key', re.compile(r'\b(?:AKIA|ASIA)[0-9A-Z]{16}\b')),
    ('阿里云 AccessKey', re.compile(r'\bLTAI[0-9A-Za-z]{12,20}\b')),
    ('腾讯云 SecretId', re.compile(r'\bAKID[0-9A-Za-z]{13,32}\b')),
    ('Google API Key', re.compile(r'\bAIza[0-9A-Za-z_\-]{35}\b')),
    ('Google OAuth Secret', re.compile(r'\bGOCSPX-[A-Za-z0-9_\-]{28}\b')),
    ('GitHub Token', re.compile(r'\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,})\b')),
    ('GitLab Token', re.compile(r'\bglpat-[A-Za-z0-9_\-]{20,}\b')),
    ('Slack Token', re.compile(r'\bxox[baprs]-[A-Za-z0-9-]{10,}\b')),
    ('Stripe Live Key', re.compile(r'\b[sr]k_live_[0-9a-zA-Z]{16,}\b')),
    ('LLM API Key', re.compile(r'\bsk-(?:ant-|proj-)?[A-Za-z0-9_\-]{32,}\b')),
    ('JWT', re.compile(r'\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}')),
    ('机器人 Webhook', re.compile(
        r'(?:oapi\.dingtalk\.com/robot/send\?access_token=|open\.feishu\.cn/open-apis/bot/v2/hook/|'
        r'qyapi\.weixin\.qq\.com/cgi-bin/webhook/send\?key=|hooks\.slack\.com/services/)[\w\-/]{8,}')),
    ('URL 内嵌账号口令', re.compile(
        r'\b[a-z][a-z0-9+.\-]{1,15}://[^/\s:@\'"<>${}]{1,64}:[^/\s:@\'"<>${}]{3,64}@[\w.\-]+')),
    ('Authorization 字面量', re.compile(
        r'[\'"](?:Bearer\s+[A-Za-z0-9._\-]{20,}|Basic\s+[A-Za-z0-9+/=]{16,})[\'"]')),
]

# 中置信度：变量名说它是密钥，值又是个像样的字面量
SECRET_NAME = (r'pass(?:word|wd)?|pwd|secret|token|api[_\-]?key|access[_\-]?key|private[_\-]?key|'
               r'app[_\-]?secret|app[_\-]?key|client[_\-]?secret|sign(?:ing)?[_\-]?key|'
               r'encrypt(?:ion)?[_\-]?key|aes[_\-]?key|des[_\-]?key|secret[_\-]?key|'
               r'salt|credential|auth[_\-]?code|license[_\-]?key')
GENERIC_SECRET = re.compile(
    r'(?i)\b([\w$]*(?:' + SECRET_NAME + r')[\w$]*)[\'"]?\s*(?:[:=]|=>)\s*(?:const\s+)?'
    r'[rR]?([\'"])([^\'"\n]{6,200})\2')

PLACEHOLDER = re.compile(
    r'(?i)^(?:x{3,}|\*{3,}|\.{3,}|your[_\- ]|my[_\- ]|<[^>]+>|\{\{?[^}]+\}?\}|todo|changeme|'
    r'placeholder|example|sample|dummy|fake|null|none|undefined|redacted|n/?a)|'
    r'(?:your|example|placeholder|dummy|replace[_\- ]?me)')


def entropy(s: str) -> float:
    if not s:
        return 0.0
    counts = {}
    for ch in s:
        counts[ch] = counts.get(ch, 0) + 1
    n = len(s)
    return -sum(c / n * math.log2(c / n) for c in counts.values())


def looks_like_secret(value: str) -> bool:
    """字面量像不像一个真的密钥，而不是 Map 的键名、文案或占位符。"""
    if '$' in value or PLACEHOLDER.search(value):
        return False
    if re.fullmatch(r'[a-z][a-zA-Z_]*', value) and len(value) < 24:
        return False                      # 'access_token' / 'password' 这类键名
    if ' ' in value.strip() or re.search(r'[一-鿿]', value):
        return False                      # 一句话 / 文案
    if re.fullmatch(r'(?:https?://|/|\.{1,2}/|package:|assets/)[^\s]*', value) and '@' not in value:
        return False                      # 路径、URL（带口令的 URL 另有规则）
    has_digit = bool(re.search(r'\d', value))
    has_alpha = bool(re.search(r'[A-Za-z]', value))
    if has_digit and has_alpha and len(value) >= 8:
        return True
    if len(value) >= 20 and entropy(value) >= 3.2:
        return True
    return bool(re.fullmatch(r'\d{6,}', value))   # 纯数字口令：123456 这类弱口令也值得看


def mask(value: str) -> str:
    """脱敏：保留头尾一点点，够人对上号，不够别人拿去用。"""
    v = value.strip()
    if len(v) <= 6:
        return '*' * len(v)
    head = 4 if len(v) >= 12 else 2
    return f'{v[:head]}***{v[-2:]}（共 {len(v)} 位）'


def mask_line(line: str, spans) -> str:
    """把一行里的若干敏感片段替换成脱敏形式，其余原样保留。"""
    out, last = [], 0
    for s, e in sorted(spans):
        if s < last:
            continue
        out.append(line[last:s])
        out.append(mask(line[s:e]))
        last = e
    out.append(line[last:])
    return ''.join(out).rstrip()


# ---------------------------------------------------------------- 个人信息

MOBILE = re.compile(r'(?<![\d.\w])1[3-9]\d{9}(?![\d.\w])')
ID_CARD = re.compile(
    r'(?<!\d)[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?!\d)')
BANK_CARD = re.compile(r'(?<![\d.\w])\d{16,19}(?![\d.\w])')
EMAIL = re.compile(r'\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b')
PRIVATE_IP = re.compile(
    r'(?<![\d.])(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|'
    r'172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})(?![\d.])')
INTERNAL_HOST = re.compile(
    r'(?i)\b(?:https?|wss?)://[\w.\-]*(?:\.(?:internal|intra|corp|lan|local|test)\b|'
    r'\b(?:test|staging|stage|dev|uat|sit|pre|beta|sandbox|gray)[.\-][\w.\-]+\.[a-z]{2,})'
    r'[^\s\'"<>)]*')
LOCAL_PATH = re.compile(r'(?:/Users/|/home/|[A-Za-z]:\\\\?Users\\\\?)([A-Za-z0-9._\-]{2,32})[/\\]')

EMAIL_NOISE = re.compile(
    r'(?i)@(?:example|test|domain|email|mail|yourcompany|company|foo|bar|localhost)\.|'
    r'^(?:noreply|no-reply|git|user|name|your|xxx|email|test|admin|someone|username)@|'
    r'\.(?:png|jpg|jpeg|gif|webp|svg|dart|json|ya?ml)$|@\d+x\b')
FAKE_MOBILE = re.compile(r'^1[3-9](\d)\1{8}$|^13800138000$|^1[3-9]\d(?:0{8}|1{8}|2{8})$|^1[3-9]012345678$')


def id_card_valid(s: str) -> bool:
    weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
    check = '10X98765432'
    try:
        total = sum(int(c) * w for c, w in zip(s[:17], weights))
    except ValueError:
        return False
    return check[total % 11] == s[17].upper()


def luhn_valid(s: str) -> bool:
    if len(set(s)) <= 2:
        return False
    total, alt = 0, False
    for ch in reversed(s):
        d = int(ch)
        if alt:
            d *= 2
            if d > 9:
                d -= 9
        total += d
        alt = not alt
    return total % 10 == 0


# ---------------------------------------------------------------- 代码规则（只查 dart）

SENSITIVE_WORD = (r'token|passw(?:or)?d|passwd|pwd|secret|authorization|cookie|session[_\-]?id|'
                  r'id[_\-]?card|idcard|identity|身份证|手机号|phone|mobile|cvv|bank[_\-]?card|card[_\-]?no|'
                  r'credential|api[_\-]?key|access[_\-]?key|private[_\-]?key|otp|verif(?:y|ication)[_\-]?code|'
                  r'验证码|real[_\-]?name|address')
SENSITIVE_RE = re.compile(r'(?i)' + SENSITIVE_WORD)

LOG_CALL = re.compile(
    r'\b(?:print|debugPrint|debugPrintStack|log|logger\s*\.\s*\w+|Log\s*\.\s*\w+|_?log(?:ger)?\s*\.\s*\w+|'
    r'developer\s*\.\s*log|stdout\s*\.\s*writeln|FirebaseCrashlytics\.instance\.log|'
    r'Sentry\.capture\w+)\s*\(')
LOG_INTERCEPTOR = re.compile(
    r'\b(?:LogInterceptor|PrettyDioLogger|HttpLoggingInterceptor|CurlLoggerDioInterceptor|'
    r'TalkerDioLogger|AwesomeDioInterceptor|LoggingInterceptor)\s*\(')

STORAGE_WRITE = re.compile(
    r'(?i)\.\s*(?:setString|setStringList|setInt|write|writeAsString|writeAsStringSync|put|putAll|'
    r'setItem|save|encode)\s*\(\s*([^;]{0,160})')
SECURE_HINT = re.compile(r'(?i)secure[_]?storage|FlutterSecureStorage|keychain|keystore|EncryptedSharedPreferences')

CODE_RULES = [
    # (结果键, 正则, 说明)
    ('sec_transport', re.compile(r'badCertificateCallback|onBadCertificate|allowBadCertificates|'
                                 r'validateCertificate\s*:\s*false|\bHttpOverrides\b'),
     '证书校验被改写。回调恒返回 true 等于对任何人开放中间人攻击；确认是否只在 debug 生效'),
    ('sec_crypto', re.compile(r'(?i)\b(?:md5|sha1)\s*\.\s*convert\b|\bMD5\b|\bSHA-?1\b|'
                              r'AESMode\.ecb|[\'"/]ECB[\'"/]|\bDES(?:ede)?\b|\bRC4\b'),
     '弱算法 / 不安全模式。MD5、SHA1 不能用于口令或签名；ECB 会暴露明文结构。'
     '只用于缓存键、文件去重这类非安全用途时不算问题，要看用在哪'),
    ('sec_crypto', re.compile(r'\b(?:Key|IV)\s*\.\s*from(?:Utf8|Base64|Base16)\s*\(\s*[\'"]|'
                              r'IV\s*\.\s*fromLength\s*\(|\bKey\s*\.\s*fromLength\s*\('),
     '密钥 / IV 写死在代码里，或用固定长度的全零 IV。客户端里的密钥反编译即得；'
     'IV 必须每次随机'),
    ('sec_webview', re.compile(r'JavaScriptMode\.unrestricted|JavascriptMode\.unrestricted|'
                               r'javaScriptEnabled\s*:\s*true|setJavaScriptEnabled\s*\(\s*true'),
     'WebView 开了 JS。若加载的 URL 可被外部输入影响（deep link、接口下发、扫码），'
     '需要 URL 白名单'),
    ('sec_webview', re.compile(r'addJavaScriptChannel|javascriptChannels\s*:|addJavaScriptHandler|'
                               r'JavascriptChannel\s*\('),
     '向网页暴露了原生能力。确认 handler 里校验了来源域名，且没有暴露 token、'
     '文件读写、任意跳转这类能力'),
    ('sec_webview', re.compile(r'allowFileAccess\w*\s*[:(]\s*true|allowUniversalAccessFromFileURLs|'
                               r'allowFileAccessFromFileURLs|setAllowFileAccess\s*\(\s*true'),
     'WebView 允许访问本地文件，配合 JS 可读取应用私有目录'),
    ('sec_webview', re.compile(r'\b(?:launchUrl|launchUrlString|launch|openUrl)\s*\('),
     '外部跳转。URL 来自外部输入时要校验 scheme（只放行 https / 明确的白名单），'
     '否则可被用来拉起任意应用或 file:、intent: 等 scheme'),
    ('sec_injection', re.compile(
        r'\b(?:rawQuery|rawInsert|rawUpdate|rawDelete|execute|customSelect|customStatement|'
        r'customUpdate)\s*\(\s*(?:[rR]?[\'"][^\'"\n]*\$|[^,;)]*\+)'),
     'SQL 语句用字符串拼接 / 插值。改用 ? 占位符加参数数组'),
    ('sec_injection', re.compile(r'\bwhere\s*:\s*[rR]?[\'"][^\'"\n]*\$'),
     'where 子句里插值。改用 whereArgs'),
    ('sec_injection', re.compile(r'\b(?:File|Directory)\s*\(\s*[rR]?[\'"][^\'"\n]*\$\{?[\w.]*'
                                 r'(?:name|Name|path|Path|file|File|url|Url|id|Id|key|Key)'),
     '文件路径由变量拼出。变量来自外部（文件名、URL、接口字段）时要防 ../ 路径穿越：'
     '用 path.basename 取文件名，再校验结果仍在目标目录内'),
    ('sec_injection', re.compile(r'\bProcess\s*\.\s*(?:run|start|runSync)\s*\('),
     '执行外部进程。参数含外部输入时是命令注入点'),
    ('sec_injection', re.compile(r'\b(?:runJavaScript\w*|evaluateJavascript|evaluateJavaScript|'
                                 r'runJavascript\w*)\s*\(\s*[rR]?[\'"][^\'"\n]*\$'),
     '往网页里注入的 JS 由字符串插值拼出，变量含外部输入时是脚本注入点。用 jsonEncode 转义'),
    ('sec_injection', re.compile(r"import\s+['\"]dart:mirrors['\"]|\bFunction\s*\.\s*apply\s*\("),
     '反射 / 动态调用。调用目标或参数来自外部数据时等同于任意代码执行'),
    ('sec_debug', re.compile(
        r'[=!]=\s*[\'"](?:admin|root|test|debug|123456|12345678|888888|666666|000000|111111|password)[\'"]'),
     '和写死的账号 / 口令 / 万能验证码比较，疑似调试后门或测试入口没删'),
    ('sec_debug', re.compile(
        r'(?i)\b\w*(?:skip|bypass|disable|ignore|no)_?(?:auth|login|verify|verification|check|ssl|'
        r'cert|sign|signature|pin|captcha|encrypt)\w*\s*(?:=|:)\s*true\b|'
        r'\b\w*(?:backdoor|godmode|superuser|fakelogin|mocklogin|mockpay|testaccount)\w*\b'),
     '疑似「跳过校验」的开关或后门。确认 release 构建里不可达'),
    ('sec_debug', re.compile(
        r'\bassert\s*\((?:[^;]{0,200})(?i:signature|verify|auth|permission|token|certificate|'
        r'allowed|whitelist|isValid)'),
     '安全校验写在 assert 里。assert 在 release 构建中被整个移除，这段校验上线后不存在'),
    ('sec_privacy_api', re.compile(
        r"import\s+['\"]package:(?:device_info_plus|device_info|android_id|unique_identifier|"
        r"flutter_udid|advertising_id|app_tracking_transparency|mac_address|network_info_plus|"
        r"wifi_info_flutter|geolocator|location|flutter_contacts|contacts_service|call_log|"
        r"telephony|flutter_sms_inbox|installed_apps|device_apps|sim_card_info|carrier_info|"
        r"mobile_number|sensors_plus|battery_plus)/"),
     '采集设备标识 / 位置 / 通讯录 / 应用列表等个人信息的依赖。确认：调用发生在用户'
     '同意隐私政策之后、隐私政策里逐项列了、只取业务必需的最小范围'),
    ('sec_privacy_api', re.compile(r'\bClipboard\s*\.\s*getData\s*\('),
     '读取剪贴板。启动时或后台读取会被系统提示并被应用市场判为违规收集'),
]

RANDOM_INSECURE = re.compile(r'\bRandom\s*\(\s*\d*\s*\)')
RANDOM_CONTEXT = re.compile(r'(?i)token|nonce|salt|otp|secret|password|session|uuid|key\b|code\b|验证码')
CLEARTEXT_URL = re.compile(r'\b(?:http|ws)://[^\s\'"<>)\]}]+')
CLEARTEXT_OK = re.compile(
    r'(?i)^(?:http|ws)://(?:localhost|127\.0\.0\.1|0\.0\.0\.0|10\.0\.2\.2|\[::1\]|\$|'
    r'schemas\.android\.com|www\.w3\.org|www\.apache\.org|json-schema\.org|ns\.adobe\.com|'
    r'xmlpull\.org|www\.apple\.com/DTDs|purl\.org|example\.|www\.example\.|'
    r'creativecommons\.org|opensource\.org|unlicense\.org)')

# ---------------------------------------------------------------- 平台配置与依赖

ANDROID_PERMS = {
    'READ_CONTACTS', 'WRITE_CONTACTS', 'READ_SMS', 'RECEIVE_SMS', 'SEND_SMS', 'READ_CALL_LOG',
    'READ_PHONE_STATE', 'READ_PHONE_NUMBERS', 'ACCESS_FINE_LOCATION', 'ACCESS_BACKGROUND_LOCATION',
    'RECORD_AUDIO', 'CAMERA', 'QUERY_ALL_PACKAGES', 'REQUEST_INSTALL_PACKAGES',
    'SYSTEM_ALERT_WINDOW', 'MANAGE_EXTERNAL_STORAGE', 'WRITE_EXTERNAL_STORAGE',
    'READ_EXTERNAL_STORAGE', 'GET_ACCOUNTS', 'BIND_ACCESSIBILITY_SERVICE',
}
PLATFORM_RULES = [
    (re.compile(r'AndroidManifest\.xml$'), re.compile(r'android:usesCleartextTraffic\s*=\s*"true"'),
     '全局允许明文 HTTP。release 构建应关闭，确需放行就用 network_security_config 按域名放'),
    (re.compile(r'AndroidManifest\.xml$'), re.compile(r'android:debuggable\s*=\s*"true"'),
     'debuggable 写死为 true，release 包可被调试器附加、数据目录可被读出'),
    (re.compile(r'AndroidManifest\.xml$'), re.compile(r'android:allowBackup\s*=\s*"true"'),
     '允许 adb 备份，应用私有目录（含本地存的 token）可被整包导出'),
    (re.compile(r'AndroidManifest\.xml$'), re.compile(r'android:exported\s*=\s*"true"'),
     '组件对外导出。除启动 Activity 外，确认有 permission 保护并校验了传入的 Intent'),
    (re.compile(r'\.xml$'), re.compile(r'cleartextTrafficPermitted\s*=\s*"true"'),
     '网络安全配置里放行了明文流量，确认范围只限必要的域名'),
    (re.compile(r'\.xml$'), re.compile(r'<certificates\s+src\s*=\s*"user"'),
     '信任用户安装的 CA 证书，装了抓包证书就能解密流量。只应出现在 debug-overrides 里'),
    (re.compile(r'\.plist$'), re.compile(r'NSAllowsArbitraryLoads(?:InWebContent)?</key>\s*<true\s*/>'),
     'ATS 被整体关闭，允许任意明文 HTTP。改为按域名配置 NSExceptionDomains'),
    (re.compile(r'\.(gradle|kts)$'), re.compile(r'(?:storePassword|keyPassword)\s*[=( ]\s*[\'"][^\'"$]{3,}[\'"]'),
     '签名口令写死在构建脚本里。改为从未入库的 key.properties 或环境变量读取'),
    (re.compile(r'\.(gradle|kts)$'), re.compile(r'signingConfig\s*=?\s*signingConfigs\.(?:getByName\(\s*"debug"\s*\)|debug)'),
     'release 构建用了 debug 签名（Flutter 模板的默认值）。上架前必须换成正式签名'),
]


# ---------------------------------------------------------------- 主流程


def _git(root, *args):
    try:
        out = subprocess.run(['git', '-C', root, *args], capture_output=True, text=True, timeout=20)
        return out.stdout if out.returncode == 0 else None
    except (OSError, subprocess.SubprocessError):
        return None


def iter_files(root):
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for fn in sorted(filenames):
            yield os.path.join(dirpath, fn)


def in_string_or_comment(line: str, pos: int) -> bool:
    """这个位置是不是落在字符串字面量或注释里（粗判，够用来压掉数字常量的误报）。"""
    before = line[:pos]
    if '//' in before or before.lstrip().startswith(('*', '#', '<!--', '/*')):
        return True
    return before.count("'") % 2 == 1 or before.count('"') % 2 == 1


def scan(root: str, results: dict, source: dict):
    """扫描整个 package 目录，把线索追加进 results，把脱敏后的行存进 source。

    source[rel] 是「行号 -> 脱敏后的那一行」的字典；scan_package 输出证据时优先
    取这里的，保证敏感值不会被原样打到终端。
    """
    tracked = _git(root, 'ls-files')
    tracked_set = set(tracked.splitlines()) if tracked is not None else None
    # 被 .gitignore 忽略的文件不会入库，pub 发布时也会跳过：只报「敏感文件存在」这一条，
    # 不再逐行扫内容——否则 Generated.xcconfig、local.properties 这类本机生成物
    # 会刷出一屏「开发者本机路径」。
    ignored = _git(root, 'ls-files', '--others', '--ignored', '--exclude-standard')
    ignored_set = set(ignored.splitlines()) if ignored is not None else set()
    results['_sec_meta'] = {'git': tracked is not None, 'files': 0}
    cur = {'lines': []}       # 当前正在扫的文件的行，供 add 取证据

    spans_by_line = {}        # (文件, 行号) -> 这一行里所有要脱敏的片段

    def add(key, rel, line_no, snippet, note, spans=None):
        tag = ''
        top = rel.split('/', 1)[0]
        if top in ('test', 'integration_test', 'example'):
            tag = f'〔在 {top}/ 下：没被 .pubignore 排除的话会随包发布〕'
        results[key].append({'file': rel, 'line': line_no, 'snippet': snippet,
                             'note': tag + note})
        if not line_no:
            return
        if line_no > len(cur['lines']):
            return
        # 同一行可能命中好几样（注释里既有手机号又有身份证号）：片段要**累加**后
        # 从原文重新脱敏一次。逐次覆盖的话，后一条会把前一条盖回明文。
        acc = spans_by_line.setdefault((rel, line_no), [])
        acc.extend(spans or [])
        source.setdefault(rel, {})[line_no] = mask_line(cur['lines'][line_no - 1], acc)[:400]

    for path in iter_files(root):
        rel = os.path.relpath(path, root).replace(os.sep, '/')
        ext = os.path.splitext(rel)[1].lower()

        # ---- 敏感文件：存在即线索
        for pat, what in SENSITIVE_FILES:
            if pat.search(rel):
                if tracked_set is None:
                    state = '不是 git 仓库，无法判断是否入库'
                elif rel in tracked_set:
                    state = '**已被 git 跟踪**——删文件不够，凭据要轮换，历史要清'
                elif rel in ignored_set:
                    state = '已被 .gitignore 忽略，不会入库；确认它也没被打进发布包或 CI 产物'
                else:
                    state = '未被 git 跟踪（确认 .gitignore 与 .pubignore 都覆盖到了）'
                add('sec_file', rel, 0, what, state)
                break

        if rel in ignored_set:
            continue
        if ext not in TEXT_EXT and not re.search(r'(^|/)\.env', rel):
            continue
        if rel.endswith(('.lock', '.g.dart', '.freezed.dart', '.pb.dart', '.min.js')):
            continue
        try:
            if os.path.getsize(path) > MAX_BYTES:
                continue
            raw = open(path, encoding='utf-8', errors='replace').read()
        except OSError:
            continue
        results['_sec_meta']['files'] += 1
        lines = raw.splitlines()
        cur['lines'] = lines
        is_dart = ext == '.dart'
        top = rel.split('/', 1)[0]
        is_shipping_code = is_dart and top in ('lib', 'bin')

        for no, line in enumerate(lines, 1):
            if len(line) > 2000:          # 压缩过的单行文件，没法给有意义的证据
                continue

            # ---- 密钥：高置信度
            hit_secret = False
            for name, pat in PROVIDER_SECRETS:
                m = pat.search(line)
                if m:
                    add('sec_secret', rel, no, name,
                        '格式与该类凭据吻合。确认是真凭据后：先去控制台吊销 / 轮换，再改代码',
                        [m.span()])
                    hit_secret = True
                    break
            # ---- 密钥：变量名 + 字面量
            if not hit_secret:
                for m in GENERIC_SECRET.finditer(line):
                    if looks_like_secret(m.group(3)):
                        add('sec_secret', rel, no, f'{m.group(1)} = 字面量',
                            '变量名指向凭据且值是写死的字面量。客户端代码里的任何密钥都能被'
                            '反编译拿到，--dart-define 也一样',
                            [m.span(3)])
                        hit_secret = True
                        break

            # ---- 个人信息
            for m in ID_CARD.finditer(line):
                if id_card_valid(m.group(0)):
                    add('sec_pii', rel, no, '身份证号（校验位有效）',
                        '18 位且校验位正确，极可能是真实证件号', [m.span()])
            for m in MOBILE.finditer(line):
                if in_string_or_comment(line, m.start()) and not FAKE_MOBILE.match(m.group(0)):
                    add('sec_pii', rel, no, '手机号', '疑似真实手机号',
                        [m.span()])
            for m in BANK_CARD.finditer(line):
                if in_string_or_comment(line, m.start()) and luhn_valid(m.group(0)):
                    add('sec_pii', rel, no, '银行卡号（Luhn 校验通过）', '疑似真实卡号',
                        [m.span()])
            if ext != '.md' or top not in ('CHANGELOG.md', 'LICENSE'):
                for m in EMAIL.finditer(line):
                    if not EMAIL_NOISE.search(m.group(0)) and (not is_dart or
                                                               in_string_or_comment(line, m.start())):
                        add('sec_pii', rel, no, '邮箱',
                            '个人 / 员工邮箱。公开的维护者联系方式可保留，测试数据与注释里的应去掉',
                            [m.span()])
            for m in PRIVATE_IP.finditer(line):
                add('sec_pii', rel, no, '内网 IP', '暴露内部网络结构；也说明这段配置没按环境区分')
            for m in INTERNAL_HOST.finditer(line):
                add('sec_pii', rel, no, '内部 / 测试环境地址',
                    '测试、预发或内网域名进了代码。确认 release 构建不会连到它，且域名本身可以公开')
            for m in LOCAL_PATH.finditer(line):
                add('sec_pii', rel, no, '开发者本机路径', '绝对路径里带着开发者的用户名',
                    [m.span(1)])

            # ---- 平台配置
            for file_pat, pat, note in PLATFORM_RULES:
                if file_pat.search(rel) and pat.search(line):
                    add('sec_platform', rel, no, pat.search(line).group(0)[:60], note,
                        [pat.search(line).span()] if 'Password' in line else None)
            if rel.endswith('AndroidManifest.xml'):
                pm = re.search(r'android\.permission\.(\w+)', line)
                if pm and pm.group(1) in ANDROID_PERMS:
                    add('sec_platform', rel, no, pm.group(1),
                        '敏感权限。确认业务确实需要、运行时才申请、隐私政策里列了用途')

            if not is_dart:
                continue
            stripped = line.strip()
            if stripped.startswith(('//', '*', '/*')):
                continue                  # 下面是代码规则，不查纯注释行

            # ---- 明文传输
            for m in CLEARTEXT_URL.finditer(line):
                if not CLEARTEXT_OK.match(m.group(0)):
                    add('sec_transport', rel, no, m.group(0)[:60],
                        '明文协议。链路上任何一跳都能看到并篡改内容；iOS ATS 与 Android 9+ 默认还会直接拦掉')

            if not is_shipping_code:
                continue                  # 以下规则只对会进产物的代码有意义

            for key, pat, note in CODE_RULES:
                m = pat.search(line)
                if m:
                    add(key, rel, no, m.group(0).strip()[:70], note)

            # ---- 日志里的敏感字段
            lm = LOG_CALL.search(line)
            if lm:
                # 日志调用常跨行，往后多看几行直到括号大致配平
                call = line[lm.start():]
                extra = no
                while call.count('(') > call.count(')') and extra < min(len(lines), no + 6):
                    call += ' ' + lines[extra].strip()
                    extra += 1
                sm = SENSITIVE_RE.search(call[lm.end() - lm.start():])
                if sm:
                    add('sec_log', rel, no, f'日志含 {sm.group(0)}',
                        '日志里出现敏感字段。release 包的日志能被 logcat / 控制台 / 崩溃上报读到；'
                        '确认有 kDebugMode 保护，或对值做了脱敏')
            im = LOG_INTERCEPTOR.search(line)
            if im:
                add('sec_log', rel, no, im.group(0).rstrip('('),
                    '网络日志拦截器会打印请求头（含 Authorization / Cookie）和请求体。'
                    '必须只在 debug 下添加：if (kDebugMode) dio.interceptors.add(...)')

            # ---- 明文落盘
            wm = STORAGE_WRITE.search(line)
            if wm and SENSITIVE_RE.search(wm.group(1)) and not SECURE_HINT.search(raw):
                add('sec_storage', rel, no, wm.group(0)[:70].strip(),
                    '敏感数据写进了普通存储。SharedPreferences / 文件 / Hive 都是明文，'
                    'root 设备与备份可直接读出；凭据应放 Keychain / Keystore（flutter_secure_storage）')
            if re.search(r'\bClipboard\s*\.\s*setData\s*\(', line) and SENSITIVE_RE.search(line):
                add('sec_storage', rel, no, 'Clipboard.setData',
                    '敏感数据写进剪贴板，其他应用都能读到')

            # ---- 不安全的随机数
            rm = RANDOM_INSECURE.search(line)
            if rm:
                ctx = ' '.join(lines[max(0, no - 4):no + 3])
                if RANDOM_CONTEXT.search(ctx):
                    add('sec_crypto', rel, no, rm.group(0),
                        'Random() 是可预测的伪随机数。用于令牌、验证码、盐、密钥、会话 ID 时'
                        '必须换成 Random.secure()')

    _scan_pubspec(root, add, cur)
    _scan_history(root, results)
    _collapse(results, 'sec_pii')
    _collapse(results, 'sec_transport')


def _collapse(results, key):
    """同一个文件里同一类线索只留第一条，其余计数。

    一份配置里出现二十次内网地址是一个问题，不是二十个；逐条列出来只会把
    真正要紧的那几条淹掉。
    """
    first, extra, out = {}, {}, []
    for h in results.get(key, []):
        sig = (h['file'], h['snippet'] if key == 'sec_pii' else h['note'])
        if sig in first:
            extra[sig] = extra.get(sig, 0) + 1
            continue
        first[sig] = h
        out.append(h)
    for sig, n in extra.items():
        first[sig]['note'] += f'（同文件另有 {n} 处同类，未逐条列出）'
    if key in results:
        results[key] = out


def _scan_pubspec(root, add, cur):
    path = os.path.join(root, 'pubspec.yaml')
    try:
        lines = open(path, encoding='utf-8').read().splitlines()
    except OSError:
        return
    cur['lines'] = lines
    for no, line in enumerate(lines, 1):
        if re.match(r'^dependency_overrides\s*:', line):
            add('sec_supply', 'pubspec.yaml', no, 'dependency_overrides',
                '强制覆盖了依赖版本，绕过了版本求解。确认覆盖到的不是一个来源不明的 fork')
        if re.match(r'^\s+[\w_]+\s*:\s*any\s*$', line):
            add('sec_supply', 'pubspec.yaml', no, line.strip(),
                '版本约束为 any，上游发任何新版本都会被直接拉进来')
        if re.match(r'^\s+git\s*:', line):
            block = '\n'.join(lines[no - 1:no + 5])
            if not re.search(r'\bref\s*:', block):
                add('sec_supply', 'pubspec.yaml', no, 'git 依赖未指定 ref',
                    'git 依赖没有锁定 commit / tag，对方仓库的任何改动下次 pub get 就生效')
        m = re.search(r'\burl\s*:\s*(http://\S+)', line)
        if m:
            add('sec_supply', 'pubspec.yaml', no, m.group(1)[:60],
                '依赖源走明文 HTTP，包内容可在传输中被替换')


def _scan_history(root, results):
    """敏感文件是不是曾经被提交过。删掉文件不等于从历史里消失。"""
    out = _git(root, 'log', '--all', '--diff-filter=A', '--name-only', '--format=')
    if out is None:
        return
    current = {h['file'] for h in results.get('sec_file', [])}
    seen = set()
    for name in out.splitlines():
        name = name.strip()
        if not name or name in seen or name in current:
            continue
        seen.add(name)
        if name.split('/', 1)[0] in SKIP_DIRS:
            continue
        for pat, what in SENSITIVE_FILES:
            if pat.search(name):
                if not os.path.exists(os.path.join(root, name)):
                    results['sec_file'].append({
                        'file': name, 'line': 0, 'snippet': f'{what}（已从工作区删除）',
                        'note': '**git 历史里提交过这个文件**。它仍可从历史中取出，'
                                '里面的凭据要按已泄漏处理：轮换，并用 git filter-repo 清历史'})
                break


def find_secrets_in_text(text: str):
    """给 verify_report.py 用：报告正文里是不是把完整凭据抄进去了。"""
    found = []
    for no, line in enumerate(text.splitlines(), 1):
        for name, pat in PROVIDER_SECRETS:
            m = pat.search(line)
            if m and '***' not in m.group(0):
                found.append((no, name))
                break
        for m in ID_CARD.finditer(line):
            if id_card_valid(m.group(0)):
                found.append((no, '身份证号'))
    return found
