using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Xml;

[assembly: AssemblyTitle("NSCloudDrive.TeraBoxBridge")]
[assembly: AssemblyDescription("NS Cloud Drive Built-in TeraBox WebDAV Bridge")]
[assembly: AssemblyProduct("NS Cloud Drive")]
[assembly: AssemblyVersion("2.0.0.0")]
[assembly: AssemblyFileVersion("2.0.0.0")]

namespace NSCloudDrive.Bridge
{
    internal sealed class TeraBoxWebSession
    {
        public string BaseUrl { get; set; }
        public string Cookie { get; set; }
        public string UserAgent { get; set; }
        public string JsToken { get; set; }
        public string SignedIn { get; set; }
    }

    internal sealed class TeraBoxEntry
    {
        public long FsId { get; set; }
        public string Name { get; set; }
        public string Path { get; set; }
        public long Size { get; set; }
        public bool IsDir { get; set; }
        public long ServerMtime { get; set; }
        public string Md5 { get; set; }
    }

    internal sealed class CachedDir
    {
        public DateTime CachedUtc { get; set; }
        public List<TeraBoxEntry> Entries { get; set; }
    }

    internal sealed class CachedDlink
    {
        public DateTime CachedUtc { get; set; }
        public string Url { get; set; }
    }

    internal sealed class BridgeMetrics
    {
        public long Uploads;
        public long UploadBytes;
        public long Reads;
        public long ReadBytes;
        public long Errors;
        public long Throttled;
        private readonly object _errLock = new object();
        private string _lastError;

        public void RecordError(string message)
        {
            Interlocked.Increment(ref Errors);
            if (!string.IsNullOrWhiteSpace(message))
            {
                lock (_errLock)
                {
                    _lastError = message;
                }
            }
        }

        public string GetLastError()
        {
            lock (_errLock)
            {
                return _lastError;
            }
        }
    }

    internal sealed class HttpExceptionWithStatus : Exception
    {
        public int StatusCode { get; private set; }
        public HttpExceptionWithStatus(int statusCode, string message) : base(message)
        {
            StatusCode = statusCode;
        }
    }

    internal static class Program
    {
        private static readonly byte[] BridgeEntropy = Encoding.UTF8.GetBytes("CloudPlayX.v1.secret");

        private static int Main(string[] args)
        {
            try
            {
                ServicePointManager.SecurityProtocol =
                    SecurityProtocolType.Tls12 | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls;
                ServicePointManager.DefaultConnectionLimit = 32;
            }
            catch
            {
                // Ignore if older TLS flags are unavailable.
            }

            if (args == null || args.Length == 0)
            {
                PrintUsage();
                return 1;
            }

            string command = args[0].Trim();
            if (string.Equals(command, "--help", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(command, "-h", StringComparison.OrdinalIgnoreCase))
            {
                PrintUsage();
                return 0;
            }

            if (!string.Equals(command, "terabox-bridge", StringComparison.OrdinalIgnoreCase))
            {
                Console.Error.WriteLine("Unsupported command: " + command);
                PrintUsage();
                return 1;
            }

            int port = 0;
            string homeDir = null;

            for (int i = 1; i < args.Length; i++)
            {
                string arg = args[i];
                if (string.Equals(arg, "--help", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(arg, "-h", StringComparison.OrdinalIgnoreCase))
                {
                    PrintUsage();
                    return 0;
                }
                if (string.Equals(arg, "--port", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    if (!int.TryParse(args[++i], NumberStyles.Integer, CultureInfo.InvariantCulture, out port))
                    {
                        Console.Error.WriteLine("Invalid --port value.");
                        return 1;
                    }
                }
                else if (arg.StartsWith("--port=", StringComparison.OrdinalIgnoreCase))
                {
                    if (!int.TryParse(arg.Substring(7), NumberStyles.Integer, CultureInfo.InvariantCulture, out port))
                    {
                        Console.Error.WriteLine("Invalid --port value.");
                        return 1;
                    }
                }
                else if (string.Equals(arg, "--home", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    homeDir = args[++i];
                }
                else if (arg.StartsWith("--home=", StringComparison.OrdinalIgnoreCase))
                {
                    homeDir = arg.Substring(7);
                }
            }

            if (port <= 0 || port > 65535)
            {
                Console.Error.WriteLine("Error: --port is required (1..65535).");
                return 1;
            }

            if (string.IsNullOrWhiteSpace(homeDir))
            {
                string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                homeDir = Path.Combine(localAppData, "NSCloudDrive", "terabox-bridge");
            }

            homeDir = Path.GetFullPath(homeDir);
            if (!Directory.Exists(homeDir))
            {
                Console.Error.WriteLine("Error: bridge home directory does not exist.");
                return 1;
            }

            string bridgePassword;
            TeraBoxWebSession session;
            try
            {
                bridgePassword = LoadDpapiString(Path.Combine(homeDir, "terabox.bridge.key"));
                string sessionJson = LoadDpapiString(Path.Combine(homeDir, "terabox.websession.key"));
                var serializer = new JavaScriptSerializer();
                session = serializer.Deserialize<TeraBoxWebSession>(sessionJson);
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("Failed to load bridge credentials: " + ex.Message);
                return 2;
            }

            if (string.IsNullOrEmpty(bridgePassword) || session == null || string.IsNullOrWhiteSpace(session.Cookie))
            {
                Console.Error.WriteLine("Bridge credentials or TeraBox web session are missing.");
                return 2;
            }

            string cacheDir = Path.Combine(homeDir, "cache");
            Directory.CreateDirectory(cacheDir);

            using (var cts = new CancellationTokenSource())
            using (var client = new TeraBoxApiClient(session, cacheDir))
            using (var server = new WebDavBridgeServer(port, bridgePassword, client, cts))
            {
                Console.CancelKeyPress += (sender, e) =>
                {
                    e.Cancel = true;
                    cts.Cancel();
                };

                try
                {
                    server.Start();
                }
                catch (Exception ex)
                {
                    Console.Error.WriteLine("Failed to bind WebDAV bridge listener: " + ex.Message);
                    return 3;
                }

                try
                {
                    WaitHandle.WaitAny(new[] { cts.Token.WaitHandle });
                }
                catch (ObjectDisposedException)
                {
                }
            }

            return 0;
        }

        private static string LoadDpapiString(string filePath)
        {
            if (!File.Exists(filePath))
            {
                throw new FileNotFoundException("Missing credential file.", Path.GetFileName(filePath));
            }
            byte[] encrypted = File.ReadAllBytes(filePath);
            byte[] plain = ProtectedData.Unprotect(encrypted, BridgeEntropy, DataProtectionScope.CurrentUser);
            return Encoding.UTF8.GetString(plain);
        }

        private static void PrintUsage()
        {
            Console.WriteLine("NSCloudDrive.TeraBoxBridge - Built-in TeraBox WebDAV bridge");
            Console.WriteLine("Usage: NSCloudDrive.TeraBoxBridge.exe terabox-bridge --port <port> --home <dir>");
        }
    }

    internal sealed class TeraBoxApiClient : IDisposable
    {
        private const string AppId = "250528";
        private const int ChunkSizeBytes = 4 * 1024 * 1024;
        private static readonly TimeSpan DirCacheTtl = TimeSpan.FromSeconds(2);
        private static readonly TimeSpan DlinkCacheTtl = TimeSpan.FromMinutes(5);
        private static readonly TimeSpan AccountStatusCacheTtl = TimeSpan.FromSeconds(60);

        private readonly string _cookieHeader;
        private readonly string _userAgent;
        private readonly string _jsToken;
        private readonly string _cacheDir;
        private readonly HttpClient _http;
        private readonly HttpClient _streamHttp;
        private readonly ConcurrentDictionary<string, CachedDir> _dirCache = new ConcurrentDictionary<string, CachedDir>(StringComparer.Ordinal);
        private readonly ConcurrentDictionary<long, CachedDlink> _dlinkCache = new ConcurrentDictionary<long, CachedDlink>();
        private readonly object _baseUrlLock = new object();
        private readonly object _statusLock = new object();
        private string _baseUrl;
        private DateTime _statusCachedUtc = DateTime.MinValue;
        private Dictionary<string, object> _cachedStatusInfo;

        public BridgeMetrics Metrics { get; private set; }

        public TeraBoxApiClient(TeraBoxWebSession session, string cacheDir)
        {
            Metrics = new BridgeMetrics();
            _cacheDir = cacheDir;
            _baseUrl = string.IsNullOrWhiteSpace(session.BaseUrl)
                ? "https://www.terabox.com"
                : session.BaseUrl.Trim().TrimEnd('/');
            _cookieHeader = NormalizeCookieHeader(session.Cookie);
            _userAgent = string.IsNullOrWhiteSpace(session.UserAgent)
                ? "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                : session.UserAgent.Trim();
            _jsToken = string.IsNullOrWhiteSpace(session.JsToken) ? string.Empty : session.JsToken.Trim();

            var apiHandler = new HttpClientHandler
            {
                AllowAutoRedirect = false,
                UseCookies = false,
                AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
            };
            _http = new HttpClient(apiHandler)
            {
                Timeout = TimeSpan.FromSeconds(60)
            };

            var streamHandler = new HttpClientHandler
            {
                AllowAutoRedirect = false,
                UseCookies = false
            };
            _streamHttp = new HttpClient(streamHandler)
            {
                Timeout = TimeSpan.FromMinutes(30)
            };
        }

        public string CurrentBaseUrl
        {
            get { lock (_baseUrlLock) { return _baseUrl; } }
        }

        private void UpdateBaseUrl(string newBaseUrl)
        {
            if (string.IsNullOrWhiteSpace(newBaseUrl)) return;
            lock (_baseUrlLock)
            {
                _baseUrl = newBaseUrl.Trim().TrimEnd('/');
            }
        }

        private static string NormalizeCookieHeader(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return string.Empty;
            string s = raw.Trim();
            if (s.StartsWith("Cookie:", StringComparison.OrdinalIgnoreCase))
            {
                s = s.Substring(7).Trim();
            }
            if (s.IndexOf(';') >= 0 || s.StartsWith("ndus=", StringComparison.OrdinalIgnoreCase))
            {
                return s;
            }
            return "ndus=" + s;
        }

        private void ApplyApiHeaders(HttpRequestMessage req, string baseUrl)
        {
            req.Headers.TryAddWithoutValidation("Accept", "application/json, text/plain, */*");
            req.Headers.TryAddWithoutValidation("User-Agent", _userAgent);
            req.Headers.TryAddWithoutValidation("Referer", baseUrl + "/");
            req.Headers.TryAddWithoutValidation("X-Requested-With", "XMLHttpRequest");
            if (!string.IsNullOrEmpty(_cookieHeader))
            {
                req.Headers.TryAddWithoutValidation("Cookie", _cookieHeader);
            }
        }

        private string AppendJsToken(string url)
        {
            if (string.IsNullOrEmpty(_jsToken)) return url;
            string sep = url.IndexOf('?') >= 0 ? "&" : "?";
            return url + sep + "jsToken=" + Uri.EscapeDataString(_jsToken);
        }

        private async Task<Dictionary<string, object>> SendApiJsonAsync(
            HttpMethod method,
            string relativePathAndQuery,
            Func<HttpContent> contentFactory,
            CancellationToken ct)
        {
            string baseUrl = CurrentBaseUrl;
            for (int attempt = 0; attempt < 2; attempt++)
            {
                string fullUrl = AppendJsToken(baseUrl + relativePathAndQuery);
                using (var req = new HttpRequestMessage(method, fullUrl))
                {
                    ApplyApiHeaders(req, baseUrl);
                    if (contentFactory != null)
                    {
                        req.Content = contentFactory();
                    }

                    using (HttpResponseMessage resp = await _http.SendAsync(req, ct).ConfigureAwait(false))
                    {
                        string prefix = TryGetHeader(resp, "Url-Domain-Prefix");
                        int code = (int)resp.StatusCode;
                        if (code == 429 || code == 503)
                        {
                            Interlocked.Increment(ref Metrics.Throttled);
                        }

                        if (code >= 300 && code < 400 && attempt == 0 && !string.IsNullOrEmpty(prefix))
                        {
                            string switched = "https://" + prefix + ".terabox.com";
                            if (!string.Equals(switched, baseUrl, StringComparison.OrdinalIgnoreCase))
                            {
                                UpdateBaseUrl(switched);
                                baseUrl = switched;
                                continue;
                            }
                        }

                        string body = await resp.Content.ReadAsStringAsync().ConfigureAwait(false);
                        if (!resp.IsSuccessStatusCode)
                        {
                            throw new HttpExceptionWithStatus(
                                code == 429 || code == 503 ? 503 : 502,
                                "TeraBox API HTTP " + code + " on " + relativePathAndQuery);
                        }

                        var serializer = new JavaScriptSerializer { MaxJsonLength = 64 * 1024 * 1024 };
                        var dict = serializer.DeserializeObject(body) as Dictionary<string, object>;
                        if (dict == null)
                        {
                            throw new HttpExceptionWithStatus(502, "Received non-JSON response from TeraBox.");
                        }

                        int errno = GetInt(dict, "errno", 0);
                        if (errno == -6 && attempt == 0 && !string.IsNullOrEmpty(prefix))
                        {
                            string switched = "https://" + prefix + ".terabox.com";
                            if (!string.Equals(switched, baseUrl, StringComparison.OrdinalIgnoreCase))
                            {
                                UpdateBaseUrl(switched);
                                baseUrl = switched;
                                continue;
                            }
                        }

                        return dict;
                    }
                }
            }

            throw new HttpExceptionWithStatus(502, "TeraBox API failed after host redirect retry.");
        }

        private static string TryGetHeader(HttpResponseMessage resp, string name)
        {
            IEnumerable<string> vals;
            if (resp.Headers.TryGetValues(name, out vals))
            {
                foreach (string v in vals)
                {
                    if (!string.IsNullOrWhiteSpace(v)) return v.Trim();
                }
            }
            return null;
        }

        public async Task<Dictionary<string, object>> GetStatusSnapshotAsync(CancellationToken ct)
        {
            lock (_statusLock)
            {
                if (_cachedStatusInfo != null && (DateTime.UtcNow - _statusCachedUtc) < AccountStatusCacheTtl)
                {
                    return BuildStatusPayload(_cachedStatusInfo);
                }
            }

            string user = string.Empty;
            string plan = "Free";
            long quotaTotal = 0;
            long quotaUsed = 0;

            try
            {
                var login = await SendApiJsonAsync(
                    HttpMethod.Get,
                    "/api/check/login?app_id=" + AppId + "&channel=dubox&clienttype=0",
                    null,
                    ct).ConfigureAwait(false);

                if (GetInt(login, "errno", -1) == 0)
                {
                    user = GetString(login, "username");
                    if (string.IsNullOrEmpty(user)) user = GetString(login, "user_name");
                    if (string.IsNullOrEmpty(user)) user = GetString(login, "uname");
                    if (string.IsNullOrEmpty(user))
                    {
                        string uk = GetString(login, "uk");
                        if (!string.IsNullOrEmpty(uk)) user = "uk:" + uk;
                    }
                    int vipType = GetInt(login, "vip_type", 0);
                    int isVip = GetInt(login, "is_vip", 0);
                    if (vipType > 0 || isVip > 0)
                    {
                        plan = "Premium";
                    }
                }
            }
            catch (Exception ex)
            {
                Metrics.RecordError(ex.Message);
            }

            try
            {
                var quota = await SendApiJsonAsync(
                    HttpMethod.Get,
                    "/api/quota?checkexpire=1&checkfree=1",
                    null,
                    ct).ConfigureAwait(false);
                quotaTotal = GetLong(quota, "total", 0);
                quotaUsed = GetLong(quota, "used", 0);
            }
            catch (Exception ex)
            {
                Metrics.RecordError(ex.Message);
            }

            var snapshot = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "user", user },
                { "plan", plan },
                { "quotaTotal", quotaTotal },
                { "quotaUsed", quotaUsed }
            };

            lock (_statusLock)
            {
                _cachedStatusInfo = snapshot;
                _statusCachedUtc = DateTime.UtcNow;
            }

            return BuildStatusPayload(snapshot);
        }

        private Dictionary<string, object> BuildStatusPayload(Dictionary<string, object> accountInfo)
        {
            return new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "transport", "web" },
                { "user", accountInfo["user"] },
                { "plan", accountInfo["plan"] },
                { "quotaTotal", accountInfo["quotaTotal"] },
                { "quotaUsed", accountInfo["quotaUsed"] },
                { "uploads", Interlocked.Read(ref Metrics.Uploads) },
                { "uploadBytes", Interlocked.Read(ref Metrics.UploadBytes) },
                { "reads", Interlocked.Read(ref Metrics.Reads) },
                { "readBytes", Interlocked.Read(ref Metrics.ReadBytes) },
                { "errors", Interlocked.Read(ref Metrics.Errors) },
                { "lastError", Metrics.GetLastError() },
                { "throttled", Interlocked.Read(ref Metrics.Throttled) }
            };
        }

        public async Task<List<TeraBoxEntry>> ListDirectoryAsync(string normalizedDirPath, CancellationToken ct)
        {
            CachedDir cached;
            if (_dirCache.TryGetValue(normalizedDirPath, out cached) &&
                (DateTime.UtcNow - cached.CachedUtc) < DirCacheTtl)
            {
                return cached.Entries;
            }

            var entries = new List<TeraBoxEntry>();
            const int pageSize = 1000;
            for (int page = 1; page <= 200; page++)
            {
                string query = "/api/list?app_id=" + AppId +
                    "&channel=dubox&clienttype=0&dir=" + Uri.EscapeDataString(normalizedDirPath) +
                    "&page=" + page.ToString(CultureInfo.InvariantCulture) +
                    "&num=" + pageSize.ToString(CultureInfo.InvariantCulture) +
                    "&order=name&desc=0&showempty=0";

                var resp = await SendApiJsonAsync(HttpMethod.Get, query, null, ct).ConfigureAwait(false);
                int errno = GetInt(resp, "errno", -1);
                if (errno != 0)
                {
                    if (errno == -9 || errno == 31066)
                    {
                        throw new HttpExceptionWithStatus(404, "Directory not found: " + normalizedDirPath);
                    }
                    if (errno == -6)
                    {
                        throw new HttpExceptionWithStatus(401, "TeraBox session expired or invalid (errno -6).");
                    }
                    throw new HttpExceptionWithStatus(502, "TeraBox /api/list failed with errno " + errno);
                }

                object listObj;
                if (!resp.TryGetValue("list", out listObj) || !(listObj is Array))
                {
                    break;
                }

                var arr = (Array)listObj;
                int countThisPage = 0;
                foreach (object rawItem in arr)
                {
                    var item = rawItem as Dictionary<string, object>;
                    if (item == null) continue;
                    countThisPage++;

                    string itemPath = NormalizePath(GetString(item, "path"));
                    string name = GetString(item, "server_filename");
                    if (string.IsNullOrEmpty(name))
                    {
                        name = GetLeafName(itemPath);
                    }

                    entries.Add(new TeraBoxEntry
                    {
                        FsId = GetLong(item, "fs_id", 0),
                        Name = name,
                        Path = itemPath,
                        Size = GetLong(item, "size", 0),
                        IsDir = GetInt(item, "isdir", 0) == 1,
                        ServerMtime = GetLong(item, "server_mtime", 0),
                        Md5 = GetString(item, "md5")
                    });
                }

                if (countThisPage < pageSize)
                {
                    break;
                }
            }

            _dirCache[normalizedDirPath] = new CachedDir
            {
                CachedUtc = DateTime.UtcNow,
                Entries = entries
            };

            return entries;
        }

        public async Task<TeraBoxEntry> ResolveEntryAsync(string normalizedPath, CancellationToken ct)
        {
            if (normalizedPath == "/")
            {
                return new TeraBoxEntry
                {
                    FsId = 0,
                    Name = string.Empty,
                    Path = "/",
                    Size = 0,
                    IsDir = true,
                    ServerMtime = DateTimeOffsetToUnixSeconds(DateTimeOffset.UtcNow)
                };
            }

            string parent = GetParentPath(normalizedPath);
            string targetName = GetLeafName(normalizedPath);
            List<TeraBoxEntry> siblings;
            try
            {
                siblings = await ListDirectoryAsync(parent, ct).ConfigureAwait(false);
            }
            catch (HttpExceptionWithStatus ex)
            {
                if (ex.StatusCode == 404) return null;
                throw;
            }

            foreach (TeraBoxEntry e in siblings)
            {
                if (string.Equals(e.Path, normalizedPath, StringComparison.Ordinal) ||
                    string.Equals(e.Name, targetName, StringComparison.Ordinal))
                {
                    return e;
                }
            }
            return null;
        }

        public async Task<string> GetDownloadLinkAsync(long fsId, bool forceRefresh, CancellationToken ct)
        {
            CachedDlink cached;
            if (!forceRefresh && _dlinkCache.TryGetValue(fsId, out cached) &&
                (DateTime.UtcNow - cached.CachedUtc) < DlinkCacheTtl)
            {
                return cached.Url;
            }

            string query = "/api/filemetas?app_id=" + AppId +
                "&channel=dubox&clienttype=0&dlink=1&fsids=" +
                Uri.EscapeDataString("[" + fsId.ToString(CultureInfo.InvariantCulture) + "]");

            var resp = await SendApiJsonAsync(HttpMethod.Get, query, null, ct).ConfigureAwait(false);
            int errno = GetInt(resp, "errno", -1);
            if (errno != 0)
            {
                throw new HttpExceptionWithStatus(502, "TeraBox filemetas failed with errno " + errno);
            }

            object infoObj;
            if (!resp.TryGetValue("info", out infoObj) || !(infoObj is Array))
            {
                throw new HttpExceptionWithStatus(404, "File metadata missing download link.");
            }

            string dlink = null;
            foreach (object itemObj in (Array)infoObj)
            {
                var item = itemObj as Dictionary<string, object>;
                if (item == null) continue;
                dlink = GetString(item, "dlink");
                if (!string.IsNullOrWhiteSpace(dlink)) break;
            }

            if (string.IsNullOrWhiteSpace(dlink))
            {
                throw new HttpExceptionWithStatus(502, "TeraBox filemetas returned empty dlink.");
            }

            _dlinkCache[fsId] = new CachedDlink
            {
                CachedUtc = DateTime.UtcNow,
                Url = dlink
            };
            return dlink;
        }

        public async Task StreamDownloadAsync(
            TeraBoxEntry entry,
            string rangeHeader,
            HttpListenerResponse outResp,
            CancellationToken ct)
        {
            long totalSize = entry.Size;
            long rangeStart = 0;
            long rangeEnd = totalSize - 1;
            bool isRange = false;

            if (!string.IsNullOrWhiteSpace(rangeHeader))
            {
                if (!TryParseByteRange(rangeHeader, totalSize, out rangeStart, out rangeEnd))
                {
                    outResp.StatusCode = 416;
                    outResp.AddHeader("Content-Range", "bytes */" + totalSize.ToString(CultureInfo.InvariantCulture));
                    outResp.ContentLength64 = 0;
                    return;
                }
                isRange = true;
            }

            if (totalSize == 0)
            {
                outResp.StatusCode = 200;
                outResp.ContentType = "application/octet-stream";
                outResp.AddHeader("Accept-Ranges", "bytes");
                outResp.ContentLength64 = 0;
                Interlocked.Increment(ref Metrics.Reads);
                return;
            }

            for (int linkAttempt = 0; linkAttempt < 2; linkAttempt++)
            {
                string dlink = await GetDownloadLinkAsync(entry.FsId, linkAttempt > 0, ct).ConfigureAwait(false);
                HttpResponseMessage upstream = await SendDownloadRequestFollowRedirectsAsync(
                    dlink,
                    isRange ? "bytes=" + rangeStart.ToString(CultureInfo.InvariantCulture) + "-" + rangeEnd.ToString(CultureInfo.InvariantCulture) : null,
                    ct).ConfigureAwait(false);

                using (upstream)
                {
                    int status = (int)upstream.StatusCode;
                    if ((status == 403 || status == 404 || status == 410) && linkAttempt == 0)
                    {
                        CachedDlink removedDlink;
                        _dlinkCache.TryRemove(entry.FsId, out removedDlink);
                        continue;
                    }
                    if (status == 429 || status == 503)
                    {
                        Interlocked.Increment(ref Metrics.Throttled);
                        throw new HttpExceptionWithStatus(503, "TeraBox CDN rate-limited download.");
                    }
                    if (!upstream.IsSuccessStatusCode)
                    {
                        throw new HttpExceptionWithStatus(502, "TeraBox download upstream returned HTTP " + status);
                    }

                    long expectedLen = (isRange && status == 206) ? (rangeEnd - rangeStart + 1) : totalSize;
                    if (upstream.Content.Headers.ContentLength.HasValue)
                    {
                        expectedLen = upstream.Content.Headers.ContentLength.Value;
                    }

                    if (isRange && status == 206)
                    {
                        outResp.StatusCode = 206;
                        if (upstream.Content.Headers.ContentRange != null)
                        {
                            outResp.AddHeader("Content-Range", upstream.Content.Headers.ContentRange.ToString());
                        }
                        else
                        {
                            outResp.AddHeader("Content-Range",
                                "bytes " + rangeStart.ToString(CultureInfo.InvariantCulture) + "-" +
                                rangeEnd.ToString(CultureInfo.InvariantCulture) + "/" +
                                totalSize.ToString(CultureInfo.InvariantCulture));
                        }
                    }
                    else
                    {
                        outResp.StatusCode = 200;
                    }

                    outResp.ContentType = "application/octet-stream";
                    outResp.AddHeader("Accept-Ranges", "bytes");
                    outResp.ContentLength64 = expectedLen;

                    long copied = 0;
                    using (Stream src = await upstream.Content.ReadAsStreamAsync().ConfigureAwait(false))
                    {
                        byte[] buf = new byte[65536];
                        int read;
                        while ((read = await src.ReadAsync(buf, 0, buf.Length, ct).ConfigureAwait(false)) > 0)
                        {
                            await outResp.OutputStream.WriteAsync(buf, 0, read, ct).ConfigureAwait(false);
                            copied += read;
                        }
                    }

                    Interlocked.Increment(ref Metrics.Reads);
                    Interlocked.Add(ref Metrics.ReadBytes, copied);
                    return;
                }
            }
        }

        private async Task<HttpResponseMessage> SendDownloadRequestFollowRedirectsAsync(
            string initialUrl,
            string rangeValue,
            CancellationToken ct)
        {
            string currentUrl = initialUrl;
            for (int hop = 0; hop < 6; hop++)
            {
                using (var req = new HttpRequestMessage(HttpMethod.Get, currentUrl))
                {
                    req.Headers.TryAddWithoutValidation("User-Agent", _userAgent);
                    if (!string.IsNullOrEmpty(rangeValue))
                    {
                        req.Headers.TryAddWithoutValidation("Range", rangeValue);
                    }

                    Uri uri = new Uri(currentUrl, UriKind.Absolute);
                    if (IsTrustedCookieHost(uri.Host) && !string.IsNullOrEmpty(_cookieHeader))
                    {
                        req.Headers.TryAddWithoutValidation("Cookie", _cookieHeader);
                        req.Headers.TryAddWithoutValidation("Referer", CurrentBaseUrl + "/");
                    }

                    HttpResponseMessage resp = await _streamHttp.SendAsync(
                        req,
                        HttpCompletionOption.ResponseHeadersRead,
                        ct).ConfigureAwait(false);

                    int code = (int)resp.StatusCode;
                    if (code >= 300 && code < 400 && resp.Headers.Location != null)
                    {
                        Uri nextUri = resp.Headers.Location.IsAbsoluteUri
                            ? resp.Headers.Location
                            : new Uri(uri, resp.Headers.Location);
                        resp.Dispose();
                        currentUrl = nextUri.ToString();
                        continue;
                    }

                    return resp;
                }
            }

            throw new HttpExceptionWithStatus(502, "Too many redirects resolving TeraBox download link.");
        }

        private static bool IsTrustedCookieHost(string host)
        {
            if (string.IsNullOrWhiteSpace(host)) return false;
            return host.Equals("127.0.0.1", StringComparison.OrdinalIgnoreCase) ||
                host.Equals("localhost", StringComparison.OrdinalIgnoreCase) ||
                host.EndsWith(".terabox.com", StringComparison.OrdinalIgnoreCase) ||
                host.Equals("terabox.com", StringComparison.OrdinalIgnoreCase) ||
                host.EndsWith(".1024tera.com", StringComparison.OrdinalIgnoreCase) ||
                host.EndsWith(".1024terabox.com", StringComparison.OrdinalIgnoreCase) ||
                host.EndsWith(".teraboxapp.com", StringComparison.OrdinalIgnoreCase) ||
                host.EndsWith(".nephobox.com", StringComparison.OrdinalIgnoreCase);
        }

        public async Task CreateDirectoryAsync(string normalizedPath, CancellationToken ct)
        {
            if (normalizedPath == "/")
            {
                throw new HttpExceptionWithStatus(405, "Root already exists.");
            }

            TeraBoxEntry existing = await ResolveEntryAsync(normalizedPath, ct).ConfigureAwait(false);
            if (existing != null)
            {
                throw new HttpExceptionWithStatus(405, "Directory or file already exists.");
            }

            string parent = GetParentPath(normalizedPath);
            if (parent != "/")
            {
                TeraBoxEntry parentEntry = await ResolveEntryAsync(parent, ct).ConfigureAwait(false);
                if (parentEntry == null || !parentEntry.IsDir)
                {
                    throw new HttpExceptionWithStatus(409, "Parent directory does not exist.");
                }
            }

            string query = "/api/create?isdir=1&rtype=0&app_id=" + AppId + "&channel=dubox&clienttype=0";
            var resp = await SendApiJsonAsync(
                HttpMethod.Post,
                query,
                () => new FormUrlEncodedContent(new[]
                {
                    new KeyValuePair<string, string>("path", normalizedPath),
                    new KeyValuePair<string, string>("isdir", "1"),
                    new KeyValuePair<string, string>("block_list", "[]")
                }),
                ct).ConfigureAwait(false);

            int errno = GetInt(resp, "errno", -1);
            if (errno != 0)
            {
                if (errno == -8) throw new HttpExceptionWithStatus(405, "Directory already exists.");
                throw new HttpExceptionWithStatus(502, "TeraBox mkdir failed with errno " + errno);
            }

            InvalidateDirectoryAndAncestors(normalizedPath);
        }

        public async Task<bool> UploadFileAsync(string normalizedPath, Stream requestStream, CancellationToken ct)
        {
            TeraBoxEntry existing = await ResolveEntryAsync(normalizedPath, ct).ConfigureAwait(false);
            if (existing != null && existing.IsDir)
            {
                throw new HttpExceptionWithStatus(409, "Cannot overwrite a directory with a file.");
            }

            string tempFile = Path.Combine(_cacheDir, "upload-" + Guid.NewGuid().ToString("N") + ".tmp");
            try
            {
                long totalBytes = 0;
                var blockHashes = new List<string>();
                string contentMd5 = string.Empty;
                string sliceMd5 = string.Empty;

                using (var fs = new FileStream(tempFile, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None, 65536, true))
                using (var fullMd5 = MD5.Create())
                using (var sliceMd5Alg = MD5.Create())
                using (var chunkMd5 = MD5.Create())
                {
                    byte[] buffer = new byte[65536];
                    int chunkBytes = 0;
                    int sliceBytesRemaining = 262144;
                    int read;
                    while ((read = await requestStream.ReadAsync(buffer, 0, buffer.Length, ct).ConfigureAwait(false)) > 0)
                    {
                        await fs.WriteAsync(buffer, 0, read, ct).ConfigureAwait(false);
                        totalBytes += read;
                        fullMd5.TransformBlock(buffer, 0, read, null, 0);

                        if (sliceBytesRemaining > 0)
                        {
                            int sliceTake = Math.Min(sliceBytesRemaining, read);
                            sliceMd5Alg.TransformBlock(buffer, 0, sliceTake, null, 0);
                            sliceBytesRemaining -= sliceTake;
                        }

                        int offset = 0;
                        int remaining = read;
                        while (remaining > 0)
                        {
                            int space = ChunkSizeBytes - chunkBytes;
                            int take = Math.Min(space, remaining);
                            chunkMd5.TransformBlock(buffer, offset, take, null, 0);
                            chunkBytes += take;
                            offset += take;
                            remaining -= take;

                            if (chunkBytes == ChunkSizeBytes)
                            {
                                chunkMd5.TransformFinalBlock(new byte[0], 0, 0);
                                blockHashes.Add(ToLowerHex(chunkMd5.Hash));
                                chunkMd5.Initialize();
                                chunkBytes = 0;
                            }
                        }
                    }

                    if (chunkBytes > 0)
                    {
                        chunkMd5.TransformFinalBlock(new byte[0], 0, 0);
                        blockHashes.Add(ToLowerHex(chunkMd5.Hash));
                    }

                    fullMd5.TransformFinalBlock(new byte[0], 0, 0);
                    sliceMd5Alg.TransformFinalBlock(new byte[0], 0, 0);
                    contentMd5 = ToLowerHex(fullMd5.Hash);
                    sliceMd5 = ToLowerHex(sliceMd5Alg.Hash);
                }

                if (blockHashes.Count == 0)
                {
                    blockHashes.Add("d41d8cd98f00b204e9800998ecf8427e");
                }

                var serializer = new JavaScriptSerializer();
                string blockListJson = serializer.Serialize(blockHashes.ToArray());

                string precreateQuery = "/api/precreate?app_id=" + AppId + "&channel=dubox&clienttype=0";
                var precreateResp = await SendApiJsonAsync(
                    HttpMethod.Post,
                    precreateQuery,
                    () => new FormUrlEncodedContent(new[]
                    {
                        new KeyValuePair<string, string>("path", normalizedPath),
                        new KeyValuePair<string, string>("size", totalBytes.ToString(CultureInfo.InvariantCulture)),
                        new KeyValuePair<string, string>("isdir", "0"),
                        new KeyValuePair<string, string>("autoinit", "1"),
                        new KeyValuePair<string, string>("rtype", "3"),
                        new KeyValuePair<string, string>("block_list", blockListJson),
                        new KeyValuePair<string, string>("content-md5", contentMd5),
                        new KeyValuePair<string, string>("slice-md5", sliceMd5)
                    }),
                    ct).ConfigureAwait(false);

                int preErrno = GetInt(precreateResp, "errno", -1);
                if (preErrno != 0)
                {
                    throw new HttpExceptionWithStatus(502, "TeraBox precreate failed with errno " + preErrno);
                }

                int returnType = GetInt(precreateResp, "return_type", 1);
                string uploadId = GetString(precreateResp, "uploadid");

                if (returnType != 2 && totalBytes > 0)
                {
                    string uploadHost = await ResolveUploadBaseUrlAsync(normalizedPath, uploadId, ct).ConfigureAwait(false);
                    using (var fs = new FileStream(tempFile, FileMode.Open, FileAccess.Read, FileShare.Read, 65536, true))
                    {
                        int partSeq = 0;
                        long remaining = totalBytes;
                        while (remaining > 0)
                        {
                            int toRead = (int)Math.Min(ChunkSizeBytes, remaining);
                            byte[] chunk = new byte[toRead];
                            int filled = 0;
                            while (filled < toRead)
                            {
                                int r = await fs.ReadAsync(chunk, filled, toRead - filled, ct).ConfigureAwait(false);
                                if (r <= 0) break;
                                filled += r;
                            }

                            string uploadUrl = AppendJsToken(uploadHost + "/rest/2.0/pcs/superfile2?method=upload" +
                                "&app_id=" + AppId +
                                "&channel=dubox&clienttype=0&type=tmpfile" +
                                "&path=" + Uri.EscapeDataString(normalizedPath) +
                                "&uploadid=" + Uri.EscapeDataString(uploadId ?? string.Empty) +
                                "&partseq=" + partSeq.ToString(CultureInfo.InvariantCulture));

                            using (var form = new MultipartFormDataContent())
                            using (var partContent = new ByteArrayContent(chunk, 0, filled))
                            {
                                partContent.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
                                form.Add(partContent, "file", "blob");

                                using (var req = new HttpRequestMessage(HttpMethod.Post, uploadUrl))
                                {
                                    req.Headers.TryAddWithoutValidation("User-Agent", _userAgent);
                                    req.Headers.TryAddWithoutValidation("Referer", CurrentBaseUrl + "/");
                                    if (!string.IsNullOrEmpty(_cookieHeader))
                                    {
                                        req.Headers.TryAddWithoutValidation("Cookie", _cookieHeader);
                                    }
                                    req.Content = form;

                                    using (HttpResponseMessage upResp = await _streamHttp.SendAsync(req, ct).ConfigureAwait(false))
                                    {
                                        if (!upResp.IsSuccessStatusCode)
                                        {
                                            throw new HttpExceptionWithStatus(502, "TeraBox superfile2 chunk upload returned HTTP " + (int)upResp.StatusCode);
                                        }
                                    }
                                }
                            }

                            partSeq++;
                            remaining -= filled;
                        }
                    }
                }

                string createQuery = "/api/create?app_id=" + AppId + "&channel=dubox&clienttype=0";
                var createResp = await SendApiJsonAsync(
                    HttpMethod.Post,
                    createQuery,
                    () => new FormUrlEncodedContent(new[]
                    {
                        new KeyValuePair<string, string>("path", normalizedPath),
                        new KeyValuePair<string, string>("size", totalBytes.ToString(CultureInfo.InvariantCulture)),
                        new KeyValuePair<string, string>("isdir", "0"),
                        new KeyValuePair<string, string>("rtype", "3"),
                        new KeyValuePair<string, string>("uploadid", uploadId ?? string.Empty),
                        new KeyValuePair<string, string>("block_list", blockListJson)
                    }),
                    ct).ConfigureAwait(false);

                int createErrno = GetInt(createResp, "errno", -1);
                if (createErrno != 0)
                {
                    throw new HttpExceptionWithStatus(502, "TeraBox create failed with errno " + createErrno);
                }

                if (existing != null)
                {
                    CachedDlink removedDlink;
                    _dlinkCache.TryRemove(existing.FsId, out removedDlink);
                }
                InvalidateDirectoryAndAncestors(normalizedPath);
                Interlocked.Increment(ref Metrics.Uploads);
                Interlocked.Add(ref Metrics.UploadBytes, totalBytes);
                return existing != null;
            }
            finally
            {
                try
                {
                    if (File.Exists(tempFile)) File.Delete(tempFile);
                }
                catch
                {
                }
            }
        }

        private async Task<string> ResolveUploadBaseUrlAsync(string normalizedPath, string uploadId, CancellationToken ct)
        {
            string baseUrl = CurrentBaseUrl;
            try
            {
                string locateQuery = "/rest/2.0/pcs/file?method=locateupload&app_id=" + AppId +
                    "&uploadid=" + Uri.EscapeDataString(uploadId ?? string.Empty) +
                    "&path=" + Uri.EscapeDataString(normalizedPath);
                var resp = await SendApiJsonAsync(HttpMethod.Get, locateQuery, null, ct).ConfigureAwait(false);

                object serversObj;
                if (resp.TryGetValue("servers", out serversObj) && serversObj is Array)
                {
                    foreach (object s in (Array)serversObj)
                    {
                        var dict = s as Dictionary<string, object>;
                        if (dict == null) continue;
                        string srv = GetString(dict, "server");
                        if (!string.IsNullOrWhiteSpace(srv))
                        {
                            if (!srv.StartsWith("http://", StringComparison.OrdinalIgnoreCase) &&
                                !srv.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
                            {
                                srv = "https://" + srv;
                            }
                            return srv.TrimEnd('/');
                        }
                    }
                }

                string host = GetString(resp, "host");
                if (!string.IsNullOrWhiteSpace(host))
                {
                    if (!host.StartsWith("http://", StringComparison.OrdinalIgnoreCase) &&
                        !host.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
                    {
                        host = "https://" + host;
                    }
                    return host.TrimEnd('/');
                }
            }
            catch
            {
            }

            if (baseUrl.StartsWith("http://127.0.0.1", StringComparison.OrdinalIgnoreCase) ||
                baseUrl.StartsWith("http://localhost", StringComparison.OrdinalIgnoreCase))
            {
                return baseUrl;
            }
            return "https://c-jp.terabox.com";
        }

        public async Task DeleteAsync(string normalizedPath, CancellationToken ct)
        {
            if (normalizedPath == "/")
            {
                throw new HttpExceptionWithStatus(403, "Cannot delete root directory.");
            }

            TeraBoxEntry existing = await ResolveEntryAsync(normalizedPath, ct).ConfigureAwait(false);
            if (existing == null)
            {
                throw new HttpExceptionWithStatus(404, "Target not found: " + normalizedPath);
            }

            var serializer = new JavaScriptSerializer();
            string fileListJson = serializer.Serialize(new[] { existing.Path });
            string query = "/api/filemanager?opera=delete&async=0&onnest=fail&app_id=" + AppId + "&channel=dubox&clienttype=0";

            var resp = await SendApiJsonAsync(
                HttpMethod.Post,
                query,
                () => new FormUrlEncodedContent(new[]
                {
                    new KeyValuePair<string, string>("filelist", fileListJson)
                }),
                ct).ConfigureAwait(false);

            int errno = GetInt(resp, "errno", -1);
            if (errno != 0)
            {
                throw new HttpExceptionWithStatus(502, "TeraBox delete failed with errno " + errno);
            }

            CachedDlink removedDlink;
            _dlinkCache.TryRemove(existing.FsId, out removedDlink);
            InvalidateDirectoryAndAncestors(normalizedPath);
            if (existing.IsDir)
            {
                _dirCache.Clear();
            }
        }

        public async Task<bool> MoveOrCopyAsync(string srcPath, string dstPath, bool isMove, bool overwrite, CancellationToken ct)
        {
            if (srcPath == "/" || dstPath == "/")
            {
                throw new HttpExceptionWithStatus(403, "Cannot move or copy root.");
            }

            TeraBoxEntry srcEntry = await ResolveEntryAsync(srcPath, ct).ConfigureAwait(false);
            if (srcEntry == null)
            {
                throw new HttpExceptionWithStatus(404, "Source not found: " + srcPath);
            }

            string dstParent = GetParentPath(dstPath);
            string dstName = GetLeafName(dstPath);
            if (dstParent != "/")
            {
                TeraBoxEntry parentEntry = await ResolveEntryAsync(dstParent, ct).ConfigureAwait(false);
                if (parentEntry == null || !parentEntry.IsDir)
                {
                    throw new HttpExceptionWithStatus(409, "Destination parent does not exist: " + dstParent);
                }
            }

            TeraBoxEntry dstExisting = await ResolveEntryAsync(dstPath, ct).ConfigureAwait(false);
            bool isCaseOnlyRename = isMove &&
                string.Equals(srcEntry.Path, dstPath, StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(srcEntry.Path, dstPath, StringComparison.Ordinal);
            bool existed = dstExisting != null && !isCaseOnlyRename;
            if (isCaseOnlyRename)
            {
                // Case-only rename on the same item must proceed to opera=rename rather than no-op or delete.
            }
            else if (dstExisting != null)
            {
                if (string.Equals(srcEntry.Path, dstPath, StringComparison.Ordinal))
                {
                    if (!overwrite)
                    {
                        throw new HttpExceptionWithStatus(412, "Destination exists and Overwrite is F.");
                    }
                    return true;
                }
                if (!overwrite)
                {
                    throw new HttpExceptionWithStatus(412, "Destination exists and Overwrite is F.");
                }
                await DeleteAsync(dstExisting.Path, ct).ConfigureAwait(false);
            }

            string srcParent = GetParentPath(srcEntry.Path);
            var serializer = new JavaScriptSerializer();
            string opera;
            string fileListJson;

            if (isMove && string.Equals(srcParent, dstParent, StringComparison.Ordinal))
            {
                opera = "rename";
                fileListJson = serializer.Serialize(new object[]
                {
                    new Dictionary<string, object>
                    {
                        { "path", srcEntry.Path },
                        { "newname", dstName }
                    }
                });
            }
            else
            {
                opera = isMove ? "move" : "copy";
                fileListJson = serializer.Serialize(new object[]
                {
                    new Dictionary<string, object>
                    {
                        { "path", srcEntry.Path },
                        { "dest", dstParent },
                        { "newname", dstName }
                    }
                });
            }

            string query = "/api/filemanager?opera=" + opera + "&async=0&onnest=fail&app_id=" + AppId + "&channel=dubox&clienttype=0";
            var resp = await SendApiJsonAsync(
                HttpMethod.Post,
                query,
                () => new FormUrlEncodedContent(new[]
                {
                    new KeyValuePair<string, string>("filelist", fileListJson)
                }),
                ct).ConfigureAwait(false);

            int errno = GetInt(resp, "errno", -1);
            if (errno != 0)
            {
                throw new HttpExceptionWithStatus(502, "TeraBox " + opera + " failed with errno " + errno);
            }

            InvalidateDirectoryAndAncestors(srcPath);
            InvalidateDirectoryAndAncestors(dstPath);
            if (srcEntry.IsDir)
            {
                _dirCache.Clear();
            }

            return existed;
        }

        private void InvalidateDirectoryAndAncestors(string path)
        {
            string parent = GetParentPath(path);
            CachedDir removedDir;
            _dirCache.TryRemove(parent, out removedDir);
            _dirCache.TryRemove(path, out removedDir);
        }

        private static bool TryParseByteRange(string header, long totalSize, out long start, out long end)
        {
            start = 0;
            end = totalSize - 1;
            string h = header.Trim();
            if (!h.StartsWith("bytes=", StringComparison.OrdinalIgnoreCase)) return false;
            string spec = h.Substring(6).Trim();
            int comma = spec.IndexOf(',');
            if (comma >= 0) return false;
            int dash = spec.IndexOf('-');
            if (dash < 0) return false;

            string left = spec.Substring(0, dash).Trim();
            string right = spec.Substring(dash + 1).Trim();

            if (totalSize <= 0) return false;

            if (string.IsNullOrEmpty(left))
            {
                long suffix;
                if (!long.TryParse(right, NumberStyles.Integer, CultureInfo.InvariantCulture, out suffix) || suffix <= 0)
                {
                    return false;
                }
                start = Math.Max(0, totalSize - suffix);
                end = totalSize - 1;
                return true;
            }

            if (!long.TryParse(left, NumberStyles.Integer, CultureInfo.InvariantCulture, out start) || start < 0 || start >= totalSize)
            {
                return false;
            }

            if (string.IsNullOrEmpty(right))
            {
                end = totalSize - 1;
                return true;
            }

            if (!long.TryParse(right, NumberStyles.Integer, CultureInfo.InvariantCulture, out end) || end < start)
            {
                return false;
            }

            if (end >= totalSize) end = totalSize - 1;
            return true;
        }

        public static string NormalizePath(string rawPath)
        {
            if (string.IsNullOrWhiteSpace(rawPath)) return "/";
            string s = rawPath.Replace('\\', '/').Trim();
            if (!s.StartsWith("/", StringComparison.Ordinal)) s = "/" + s;
            var parts = s.Split(new[] { '/' }, StringSplitOptions.RemoveEmptyEntries);
            var clean = new List<string>(parts.Length);
            foreach (string p in parts)
            {
                if (p == "." || p == "..")
                {
                    throw new HttpExceptionWithStatus(400, "Invalid path segment.");
                }
                clean.Add(p);
            }
            return clean.Count == 0 ? "/" : "/" + string.Join("/", clean.ToArray());
        }

        public static string GetParentPath(string normalizedPath)
        {
            if (string.IsNullOrEmpty(normalizedPath) || normalizedPath == "/") return "/";
            int idx = normalizedPath.LastIndexOf('/');
            if (idx <= 0) return "/";
            return normalizedPath.Substring(0, idx);
        }

        public static string GetLeafName(string normalizedPath)
        {
            if (string.IsNullOrEmpty(normalizedPath) || normalizedPath == "/") return string.Empty;
            int idx = normalizedPath.LastIndexOf('/');
            return idx < 0 ? normalizedPath : normalizedPath.Substring(idx + 1);
        }

        private static long DateTimeOffsetToUnixSeconds(DateTimeOffset dto)
        {
            var epoch = new DateTimeOffset(1970, 1, 1, 0, 0, 0, TimeSpan.Zero);
            return (long)(dto.ToUniversalTime() - epoch).TotalSeconds;
        }

        private static string ToLowerHex(byte[] bytes)
        {
            var sb = new StringBuilder(bytes.Length * 2);
            for (int i = 0; i < bytes.Length; i++)
            {
                sb.Append(bytes[i].ToString("x2", CultureInfo.InvariantCulture));
            }
            return sb.ToString();
        }

        private static string GetString(Dictionary<string, object> dict, string key)
        {
            object val;
            if (dict != null && dict.TryGetValue(key, out val) && val != null)
            {
                return Convert.ToString(val, CultureInfo.InvariantCulture);
            }
            return string.Empty;
        }

        private static int GetInt(Dictionary<string, object> dict, string key, int defaultValue)
        {
            object val;
            if (dict != null && dict.TryGetValue(key, out val) && val != null)
            {
                int parsed;
                if (int.TryParse(Convert.ToString(val, CultureInfo.InvariantCulture), NumberStyles.Integer, CultureInfo.InvariantCulture, out parsed))
                {
                    return parsed;
                }
            }
            return defaultValue;
        }

        private static long GetLong(Dictionary<string, object> dict, string key, long defaultValue)
        {
            object val;
            if (dict != null && dict.TryGetValue(key, out val) && val != null)
            {
                long parsed;
                if (long.TryParse(Convert.ToString(val, CultureInfo.InvariantCulture), NumberStyles.Integer, CultureInfo.InvariantCulture, out parsed))
                {
                    return parsed;
                }
            }
            return defaultValue;
        }

        public void Dispose()
        {
            _http.Dispose();
            _streamHttp.Dispose();
        }
    }

    internal sealed class WebDavBridgeServer : IDisposable
    {
        private readonly int _port;
        private readonly byte[] _expectedPasswordBytes;
        private readonly TeraBoxApiClient _client;
        private readonly CancellationTokenSource _cts;
        private readonly HttpListener _listener;

        public WebDavBridgeServer(int port, string bridgePassword, TeraBoxApiClient client, CancellationTokenSource cts)
        {
            _port = port;
            _expectedPasswordBytes = Encoding.UTF8.GetBytes(bridgePassword);
            _client = client;
            _cts = cts;
            _listener = new HttpListener();
            _listener.Prefixes.Add("http://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture) + "/");
        }

        public void Start()
        {
            _listener.Start();
            Task.Run(() => AcceptLoopAsync());
        }

        private async Task AcceptLoopAsync()
        {
            while (!_cts.IsCancellationRequested && _listener.IsListening)
            {
                HttpListenerContext ctx;
                try
                {
                    ctx = await _listener.GetContextAsync().ConfigureAwait(false);
                }
                catch (HttpListenerException)
                {
                    break;
                }
                catch (ObjectDisposedException)
                {
                    break;
                }
                catch
                {
                    continue;
                }

                var captured = ctx;
                Task ignored = Task.Run(() => HandleContextAsync(captured));
            }
        }

        private bool IsAuthorized(HttpListenerRequest req)
        {
            string auth = req.Headers["Authorization"];
            if (string.IsNullOrWhiteSpace(auth) || !auth.StartsWith("Basic ", StringComparison.OrdinalIgnoreCase))
            {
                return false;
            }

            try
            {
                byte[] decoded = Convert.FromBase64String(auth.Substring(6).Trim());
                string cred = Encoding.UTF8.GetString(decoded);
                int colon = cred.IndexOf(':');
                if (colon <= 0) return false;

                string user = cred.Substring(0, colon);
                if (!string.Equals(user, "cpx", StringComparison.Ordinal)) return false;

                byte[] actualBytes = Encoding.UTF8.GetBytes(cred.Substring(colon + 1));
                return FixedTimeEquals(_expectedPasswordBytes, actualBytes);
            }
            catch
            {
                return false;
            }
        }

        private static bool FixedTimeEquals(byte[] a, byte[] b)
        {
            if (a == null || b == null || a.Length != b.Length) return false;
            int diff = 0;
            for (int i = 0; i < a.Length; i++)
            {
                diff |= a[i] ^ b[i];
            }
            return diff == 0;
        }

        private async Task HandleContextAsync(HttpListenerContext ctx)
        {
            HttpListenerRequest req = ctx.Request;
            HttpListenerResponse resp = ctx.Response;
            try
            {
                if (!IsAuthorized(req))
                {
                    resp.StatusCode = 401;
                    resp.AddHeader("WWW-Authenticate", "Basic realm=\"NSCloudDrive TeraBox Bridge\"");
                    resp.ContentLength64 = 0;
                    return;
                }

                string rawPath = !string.IsNullOrEmpty(req.RawUrl)
                    ? req.RawUrl
                    : (req.Url != null ? req.Url.AbsolutePath : "/");
                string decodedPath = ExtractAndDecodeRequestPath(rawPath);

                if (string.Equals(decodedPath, "/.cloudplayx/health", StringComparison.OrdinalIgnoreCase))
                {
                    await WriteJsonAsync(resp, 200, new Dictionary<string, object>
                    {
                        { "ok", true },
                        { "status", "healthy" },
                        { "engine", "NSCloudDrive.TeraBoxBridge" }
                    }).ConfigureAwait(false);
                    return;
                }

                if (string.Equals(decodedPath, "/.cloudplayx/status", StringComparison.OrdinalIgnoreCase))
                {
                    var snapshot = await _client.GetStatusSnapshotAsync(_cts.Token).ConfigureAwait(false);
                    await WriteJsonAsync(resp, 200, snapshot).ConfigureAwait(false);
                    return;
                }

                if (string.Equals(decodedPath, "/.cloudplayx/shutdown", StringComparison.OrdinalIgnoreCase) &&
                    string.Equals(req.HttpMethod, "POST", StringComparison.OrdinalIgnoreCase))
                {
                    await WriteJsonAsync(resp, 200, new Dictionary<string, object> { { "ok", true } }).ConfigureAwait(false);
                    _cts.Cancel();
                    return;
                }

                string normPath = TeraBoxApiClient.NormalizePath(decodedPath);
                string method = req.HttpMethod.ToUpperInvariant();

                switch (method)
                {
                    case "OPTIONS":
                        resp.StatusCode = 200;
                        resp.AddHeader("DAV", "1, 2");
                        resp.AddHeader("Allow", "OPTIONS, PROPFIND, GET, HEAD, PUT, DELETE, MKCOL, MOVE, COPY");
                        resp.AddHeader("MS-Author-Via", "DAV");
                        resp.ContentLength64 = 0;
                        break;

                    case "PROPFIND":
                        await HandlePropfindAsync(req, resp, normPath).ConfigureAwait(false);
                        break;

                    case "HEAD":
                        await HandleHeadAsync(resp, normPath).ConfigureAwait(false);
                        break;

                    case "GET":
                        await HandleGetAsync(req, resp, normPath).ConfigureAwait(false);
                        break;

                    case "MKCOL":
                        await _client.CreateDirectoryAsync(normPath, _cts.Token).ConfigureAwait(false);
                        resp.StatusCode = 201;
                        resp.ContentLength64 = 0;
                        break;

                    case "PUT":
                        bool existed = await _client.UploadFileAsync(normPath, req.InputStream, _cts.Token).ConfigureAwait(false);
                        resp.StatusCode = existed ? 204 : 201;
                        resp.ContentLength64 = 0;
                        break;

                    case "DELETE":
                        await _client.DeleteAsync(normPath, _cts.Token).ConfigureAwait(false);
                        resp.StatusCode = 204;
                        resp.ContentLength64 = 0;
                        break;

                    case "MOVE":
                    case "COPY":
                        await HandleMoveOrCopyAsync(req, resp, normPath, method == "MOVE").ConfigureAwait(false);
                        break;

                    default:
                        resp.StatusCode = 405;
                        resp.ContentLength64 = 0;
                        break;
                }
            }
            catch (HttpExceptionWithStatus hex)
            {
                _client.Metrics.RecordError(hex.Message);
                TryWriteError(resp, hex.StatusCode, hex.Message);
            }
            catch (OperationCanceledException)
            {
                TryWriteError(resp, 503, "Bridge shutting down.");
            }
            catch (HttpListenerException)
            {
                // Client disconnected mid-stream.
            }
            catch (Exception ex)
            {
                _client.Metrics.RecordError(ex.Message);
                TryWriteError(resp, 500, "Internal bridge error.");
            }
            finally
            {
                try { resp.Close(); } catch { }
            }
        }

        private async Task HandlePropfindAsync(HttpListenerRequest req, HttpListenerResponse resp, string normPath)
        {
            string depthRaw = req.Headers["Depth"];
            int depth = 1;
            if (string.Equals(depthRaw, "0", StringComparison.OrdinalIgnoreCase)) depth = 0;
            else if (string.Equals(depthRaw, "1", StringComparison.OrdinalIgnoreCase)) depth = 1;

            TeraBoxEntry target = await _client.ResolveEntryAsync(normPath, _cts.Token).ConfigureAwait(false);
            if (target == null)
            {
                resp.StatusCode = 404;
                resp.ContentLength64 = 0;
                return;
            }

            var items = new List<TeraBoxEntry> { target };
            if (target.IsDir && depth > 0)
            {
                var children = await _client.ListDirectoryAsync(target.Path, _cts.Token).ConfigureAwait(false);
                items.AddRange(children);
            }

            byte[] xmlBytes = BuildMultistatusXml(items);
            resp.StatusCode = 207;
            resp.ContentType = "application/xml; charset=utf-8";
            resp.ContentLength64 = xmlBytes.Length;
            await resp.OutputStream.WriteAsync(xmlBytes, 0, xmlBytes.Length, _cts.Token).ConfigureAwait(false);
        }

        private async Task HandleHeadAsync(HttpListenerResponse resp, string normPath)
        {
            TeraBoxEntry entry = await _client.ResolveEntryAsync(normPath, _cts.Token).ConfigureAwait(false);
            if (entry == null)
            {
                resp.StatusCode = 404;
                resp.ContentLength64 = 0;
                return;
            }

            if (entry.IsDir)
            {
                resp.StatusCode = 200;
                resp.ContentType = "httpd/unix-directory";
                resp.ContentLength64 = 0;
                return;
            }

            resp.StatusCode = 200;
            resp.ContentType = "application/octet-stream";
            resp.AddHeader("Accept-Ranges", "bytes");
            resp.AddHeader("Last-Modified", UnixSecondsToRfc1123(entry.ServerMtime));
            resp.AddHeader("ETag", BuildEtag(entry));
            resp.ContentLength64 = entry.Size;
        }

        private async Task HandleGetAsync(HttpListenerRequest req, HttpListenerResponse resp, string normPath)
        {
            TeraBoxEntry entry = await _client.ResolveEntryAsync(normPath, _cts.Token).ConfigureAwait(false);
            if (entry == null)
            {
                resp.StatusCode = 404;
                resp.ContentLength64 = 0;
                return;
            }

            if (entry.IsDir)
            {
                resp.StatusCode = 200;
                resp.ContentType = "text/plain; charset=utf-8";
                resp.ContentLength64 = 0;
                return;
            }

            resp.AddHeader("Last-Modified", UnixSecondsToRfc1123(entry.ServerMtime));
            resp.AddHeader("ETag", BuildEtag(entry));
            string rangeHeader = req.Headers["Range"];
            await _client.StreamDownloadAsync(entry, rangeHeader, resp, _cts.Token).ConfigureAwait(false);
        }

        private async Task HandleMoveOrCopyAsync(HttpListenerRequest req, HttpListenerResponse resp, string srcPath, bool isMove)
        {
            string destHeader = req.Headers["Destination"];
            if (string.IsNullOrWhiteSpace(destHeader))
            {
                resp.StatusCode = 400;
                resp.ContentLength64 = 0;
                return;
            }

            string dstPath = TeraBoxApiClient.NormalizePath(ExtractAndDecodeRequestPath(destHeader));
            string overwriteHdr = req.Headers["Overwrite"];
            bool overwrite = !string.Equals(overwriteHdr, "F", StringComparison.OrdinalIgnoreCase);

            bool existed = await _client.MoveOrCopyAsync(srcPath, dstPath, isMove, overwrite, _cts.Token).ConfigureAwait(false);
            resp.StatusCode = existed ? 204 : 201;
            resp.ContentLength64 = 0;
        }

        private static string ExtractAndDecodeRequestPath(string rawTarget)
        {
            if (string.IsNullOrWhiteSpace(rawTarget)) return "/";
            string rawPath = rawTarget.Trim();
            if (rawPath.StartsWith("http://", StringComparison.OrdinalIgnoreCase) ||
                rawPath.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            {
                Uri absUri;
                if (!Uri.TryCreate(rawPath, UriKind.Absolute, out absUri))
                {
                    throw new HttpExceptionWithStatus(400, "Invalid request URI.");
                }
                rawPath = absUri.AbsolutePath;
            }
            int qIdx = rawPath.IndexOf('?');
            if (qIdx >= 0) rawPath = rawPath.Substring(0, qIdx);
            try
            {
                return Uri.UnescapeDataString(rawPath);
            }
            catch (UriFormatException)
            {
                throw new HttpExceptionWithStatus(400, "Invalid percent-encoding in request path.");
            }
        }

        private static byte[] BuildMultistatusXml(List<TeraBoxEntry> items)
        {
            var settings = new XmlWriterSettings
            {
                Encoding = new UTF8Encoding(false),
                Indent = false,
                OmitXmlDeclaration = false
            };

            using (var ms = new MemoryStream())
            {
                using (var xw = XmlWriter.Create(ms, settings))
                {
                    xw.WriteStartDocument();
                    xw.WriteStartElement("D", "multistatus", "DAV:");

                    foreach (TeraBoxEntry item in items)
                    {
                        xw.WriteStartElement("D", "response", "DAV:");
                        xw.WriteElementString("D", "href", "DAV:", EncodeWebDavHref(item.Path, item.IsDir));
                        xw.WriteStartElement("D", "propstat", "DAV:");
                        xw.WriteStartElement("D", "prop", "DAV:");

                        xw.WriteElementString("D", "displayname", "DAV:", item.Path == "/" ? "/" : item.Name);
                        xw.WriteStartElement("D", "resourcetype", "DAV:");
                        if (item.IsDir)
                        {
                            xw.WriteStartElement("D", "collection", "DAV:");
                            xw.WriteEndElement();
                        }
                        xw.WriteEndElement();

                        if (!item.IsDir)
                        {
                            xw.WriteElementString("D", "getcontentlength", "DAV:", item.Size.ToString(CultureInfo.InvariantCulture));
                            xw.WriteElementString("D", "getetag", "DAV:", BuildEtag(item));
                        }
                        xw.WriteElementString("D", "getlastmodified", "DAV:", UnixSecondsToRfc1123(item.ServerMtime));

                        xw.WriteEndElement(); // prop
                        xw.WriteElementString("D", "status", "DAV:", "HTTP/1.1 200 OK");
                        xw.WriteEndElement(); // propstat
                        xw.WriteEndElement(); // response
                    }

                    xw.WriteEndElement(); // multistatus
                    xw.WriteEndDocument();
                }

                return ms.ToArray();
            }
        }

        private static string EncodeWebDavHref(string normalizedPath, bool isDir)
        {
            if (normalizedPath == "/") return "/";
            var parts = normalizedPath.Split(new[] { '/' }, StringSplitOptions.RemoveEmptyEntries);
            var sb = new StringBuilder();
            for (int i = 0; i < parts.Length; i++)
            {
                sb.Append('/');
                sb.Append(Uri.EscapeDataString(parts[i]));
            }
            if (isDir) sb.Append('/');
            return sb.ToString();
        }

        private static string BuildEtag(TeraBoxEntry entry)
        {
            if (!string.IsNullOrWhiteSpace(entry.Md5))
            {
                return "\"" + entry.Md5 + "\"";
            }
            return "\"" + entry.FsId.ToString(CultureInfo.InvariantCulture) + "-" +
                entry.ServerMtime.ToString(CultureInfo.InvariantCulture) + "-" +
                entry.Size.ToString(CultureInfo.InvariantCulture) + "\"";
        }

        private static string UnixSecondsToRfc1123(long unixSeconds)
        {
            DateTimeOffset dto = unixSeconds > 0
                ? new DateTimeOffset(1970, 1, 1, 0, 0, 0, TimeSpan.Zero).AddSeconds(unixSeconds)
                : DateTimeOffset.UtcNow;
            return dto.ToString("R", CultureInfo.InvariantCulture);
        }

        private static async Task WriteJsonAsync(HttpListenerResponse resp, int statusCode, object payload)
        {
            var serializer = new JavaScriptSerializer();
            string json = serializer.Serialize(payload);
            byte[] bytes = Encoding.UTF8.GetBytes(json);
            resp.StatusCode = statusCode;
            resp.ContentType = "application/json; charset=utf-8";
            resp.ContentLength64 = bytes.Length;
            await resp.OutputStream.WriteAsync(bytes, 0, bytes.Length).ConfigureAwait(false);
        }

        private static void TryWriteError(HttpListenerResponse resp, int statusCode, string message)
        {
            try
            {
                byte[] bytes = Encoding.UTF8.GetBytes(message ?? string.Empty);
                resp.StatusCode = statusCode;
                resp.ContentType = "text/plain; charset=utf-8";
                resp.ContentLength64 = bytes.Length;
                resp.OutputStream.Write(bytes, 0, bytes.Length);
            }
            catch
            {
            }
        }

        public void Dispose()
        {
            try { _listener.Stop(); } catch { }
            try { _listener.Close(); } catch { }
        }
    }
}
