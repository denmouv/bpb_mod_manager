using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Runtime.Serialization.Json;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;

namespace BackpackMods
{
    internal sealed class Mod
    {
        internal const int Limit = 16 * 1024 * 1024;
        internal readonly Dictionary<string, byte[]> Files = new Dictionary<string, byte[]>();
        internal string Id, Label, Version, Entry, Fingerprint, ArchiveHash;
        internal byte[] Archive;
        internal int Order;

        private static void Require(bool ok, string detail)
        {
            if (!ok) throw new InvalidDataException("Mod ZIP 未通过检查：" + detail);
        }

        private static byte[] ReadBounded(Stream input, long length)
        {
            Require(length >= 0 && length <= Limit, "文件过大");
            var data = new byte[(int)length];
            int count = 0;
            while (count < data.Length)
            {
                int n = input.Read(data, count, data.Length - count);
                Require(n > 0, "文件不完整");
                count += n;
            }
            Require(input.ReadByte() == -1, "文件大小不匹配");
            return data;
        }

        private static void ValidPath(string path)
        {
            Require(path.Length <= 160, "资源路径过长");
            foreach (string part in path.Split('/'))
            {
                Require(Regex.IsMatch(part, @"\A[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,63}\z") &&
                    !part.EndsWith(".", StringComparison.Ordinal) &&
                    !Regex.IsMatch(part.Split('.')[0].ToUpperInvariant(), @"\A(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])\z"),
                    "无效文件名");
            }
        }

        private static Dictionary<string, byte[]> Extract(byte[] raw)
        {
            var files = new Dictionary<string, byte[]>(StringComparer.Ordinal);
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            long budget = Limit;
            using (var zip = new ZipArchive(new MemoryStream(raw), ZipArchiveMode.Read))
            {
                Require(zip.Entries.Count <= 256, "最多允许 256 项");
                foreach (var e in zip.Entries)
                {
                    string path = e.FullName;
                    bool directory = path.EndsWith("/", StringComparison.Ordinal);
                    if (directory) path = path.Substring(0, path.Length - 1);
                    ValidPath(path);
                    Require(names.Add(path), "路径重复");
                    int mode = (e.ExternalAttributes >> 16) & 0xf000;
                    Require(mode == 0 || mode == (directory ? 0x4000 : 0x8000), "不支持链接或特殊文件");
                    Require((e.ExternalAttributes & 0x400) == 0, "不支持目录联接");
                    if (directory)
                    {
                        Require(e.Length == 0, "目录包含数据");
                        continue;
                    }
                    budget -= e.Length;
                    Require(budget >= 0, "解压后超过 16 MiB");
                    using (var stream = e.Open()) files.Add(path, ReadBounded(stream, e.Length));
                }
            }
            Require(files.ContainsKey("mod.json") && files["mod.json"].Length <= 262144, "根目录需要有效的 mod.json");
            return files;
        }

        private static string Text(XElement root, string key, string fallback = null)
        {
            var field = root.Element(key);
            if (field == null && fallback != null) return fallback;
            Require(field != null && (string)field.Attribute("type") == "string", "需要字符串 " + key);
            return field.Value;
        }

        private static int Number(XElement root, string key, int fallback = -1)
        {
            var field = root.Element(key);
            if (field == null && fallback >= 0) return fallback;
            int number = 0;
            Require(field != null && (string)field.Attribute("type") == "number"
                && Regex.IsMatch(field.Value, @"\A[0-9]+\z") && Int32.TryParse(field.Value, out number), "无效数字 " + key);
            return number;
        }

        private static XElement Manifest(byte[] data)
        {
            var limits = new XmlDictionaryReaderQuotas {
                MaxDepth = 16, MaxStringContentLength = 262144, MaxArrayLength = 262144,
                MaxBytesPerRead = 65536, MaxNameTableCharCount = 65536
            };
            using (var reader = JsonReaderWriterFactory.CreateJsonReader(data, limits))
            {
                var root = XElement.Load(reader, LoadOptions.PreserveWhitespace);
                Require((string)root.Attribute("type") == "object", "清单格式错误");
                foreach (var obj in root.DescendantsAndSelf().Where(n => (string)n.Attribute("type") == "object"))
                {
                    var keys = new HashSet<string>(StringComparer.Ordinal);
                    foreach (var child in obj.Elements())
                        Require(child.Name.NamespaceName == "" && keys.Add(child.Name.LocalName), "清单字段重复或无效");
                }
                return root;
            }
        }

        internal static Mod Load(string path)
        {
            var mod = new Mod();
            using (var file = File.OpenRead(path)) mod.Archive = ReadBounded(file, file.Length);
            mod.ArchiveHash = Pck.Sha(mod.Archive);
            var files = Extract(mod.Archive);
            mod.Fingerprint = Pck.Sha(files["mod.json"]);
            XElement spec = Manifest(files["mod.json"]);
            Require(Text(spec, "schema") == "bpb.modpack.v1" && Text(spec, "base_game_version") == "1.1.10",
                    "需要适配 1.1.10 的标准 Mod");
            Require(Text(spec, "conflict_policy", "merge") == "merge" && Text(spec, "channel", "") == "",
                    "只支持独立插件");
            XElement plugin = spec.Element("provides_plugin_version");
            Require(plugin == null || ((string)plugin.Attribute("type") == "boolean" && plugin.Value == "false"),
                    "不支持更改原版插件版本");
            mod.Id = Text(spec, "id");
            Require(Regex.IsMatch(mod.Id, @"\A[a-z][a-z0-9_-]{0,47}\z") &&
                    !new[] { Pck.Manager, "bridge", "bpb_enhance" }.Contains(mod.Id), "标识无效或保留");
            ValidPath(mod.Id);
            mod.Label = Text(spec, "label", mod.Id);
            Require(!String.IsNullOrWhiteSpace(mod.Label) && mod.Label.Length <= 80 &&
                    !mod.Label.Any(Char.IsControl), "显示名无效");
            mod.Order = Number(spec, "install_order", 100);
            Require(mod.Order <= 9999, "安装顺序无效");
            mod.Version = Text(spec, "version");
            Require(Regex.IsMatch(mod.Version, @"\A[0-9]{1,5}(\.[0-9]{1,5}){2}\z"), "版本号无效");
            mod.Entry = Text(spec, "entrypoint");
            Require(Regex.IsMatch(mod.Entry, @"\Ares://mods/" + mod.Id + @"/([A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.gd\z"),
                    "脚本入口路径无效");
            var list = spec.Element("files");
            Require(list != null && (string)list.Attribute("type") == "array", "缺少资源列表");
            foreach (XElement item in list.Elements())
            {
                Require((string)item.Attribute("type") == "object", "资源记录格式错误");
                string src = Text(item, "src");
                string res = Text(item, "res_path");
                Require(src.StartsWith("files/mods/" + mod.Id + "/", StringComparison.Ordinal)
                    && files.ContainsKey(src) && !mod.Files.ContainsKey(res) && res == "res://" + src.Substring(6)
                    && Text(item, "kind") == "add" && Text(item, "merge", "auto") == "auto"
                    && Regex.IsMatch(src, @"\.(gd|txt|cfg|json|csv|tscn|tres|png|webp)\z"), "资源超出允许范围");
                byte[] blob = files[src];
                Require(Number(item, "bytes") == blob.Length && Text(item, "sha256") == Pck.Sha(blob),
                        "资源长度或 SHA-256 不匹配");
                var checks = item.Element("expect_contains");
                if (checks != null)
                {
                    Require((string)checks.Attribute("type") == "array" && checks.Elements().Count() <= 8, "内容断言无效");
                    foreach (var value in checks.Elements())
                        Require((string)value.Attribute("type") == "string" && value.Value.Length <= 256
                            && Pck.Utf8.GetString(blob).Contains(value.Value), "资源内容断言不符");
                }
                mod.Files.Add(res, blob);
                files.Remove(src);
            }
            Require(mod.Files.ContainsKey(mod.Entry), "入口文件未声明");
            Require(!files.Keys.Except(new[] { "mod.json", "README.md", "LICENSE", "LICENSE.md", "NOTICE.md" }).Any(),
                "包含未声明文件");
            return mod;
        }
    }
}
