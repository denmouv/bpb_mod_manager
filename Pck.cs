using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace BackpackMods
{
    internal static class Pck
    {
        internal const string Original = "b7855cbf3f16d654cc4f9a6827a8ef692b295a46070131595d9688de089ae9b3";
        internal const string Scene = "res://Core/Main.tscn";
        internal const string Manager = "bpb_market_manager";
        internal const string Market = "res://mods/" + Manager + "/";
        internal static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);

        internal static void Check(bool condition, string error)
        {
            if (!condition) throw new InvalidDataException(error);
        }

        internal static string Hex(byte[] data)
        {
            return BitConverter.ToString(data).Replace("-", "").ToLowerInvariant();
        }

        internal static string Sha(string path)
        {
            using (var stream = File.OpenRead(path))
            using (var hash = new SHA256CryptoServiceProvider()) return Hex(hash.ComputeHash(stream));
        }

        internal static string Sha(byte[] data)
        {
            using (var hash = new SHA256CryptoServiceProvider()) return Hex(hash.ComputeHash(data));
        }

        internal sealed class Entry
        {
            internal string Name;
            internal long Offset;
            internal int Size;
            internal byte[] Digest;

            internal byte[] Get(Stream file)
            {
                file.Position = Offset;
                var data = new byte[Size];
                int read = 0;
                while (read < Size)
                {
                    int part = file.Read(data, read, Size - read);
                    if (part == 0) throw new EndOfStreamException();
                    read += part;
                }
                return data;
            }

            internal void Append(Stream file, byte[] data)
            {
                Offset = file.Length;
                Size = data.Length;
                using (var md5 = MD5.Create()) Digest = md5.ComputeHash(data);
                file.Position = Offset;
                file.Write(data, 0, data.Length);
            }

            internal void Write(BinaryWriter writer)
            {
                byte[] path = Utf8.GetBytes(Name);
                Array.Resize(ref path, (path.Length + 3) & ~3);
                writer.Write(path.Length);
                writer.Write(path);
                writer.Write(Offset);
                writer.Write((long)Size);
                writer.Write(Digest);
            }
        }

        internal static List<Entry> Index(Stream input)
        {
            var result = new List<Entry>();
            var names = new HashSet<string>(StringComparer.Ordinal);
            using (var reader = new BinaryReader(input, Utf8, true))
            {
                input.Position = 0;
                Check(reader.ReadUInt32() == 0x43504447, "游戏 PCK 文件格式不符。");
                input.Position = 8;
                Check(reader.ReadUInt32() == 3, "游戏版本不符。");
                input.Position = 84;
                int count = reader.ReadInt32();
                Check(count >= 9370 && count < 20000, "游戏资源数异常。");
                for (int i = 0; i < count; i++)
                {
                    int length = reader.ReadInt32();
                    Check(length > 0 && length < 4096 && length % 4 == 0, "资源路径长度无效。");
                    var entry = new Entry {
                        Name = Utf8.GetString(reader.ReadBytes(length)).TrimEnd('\0'),
                        Offset = reader.ReadInt64(), Size = checked((int)reader.ReadInt64()),
                        Digest = reader.ReadBytes(16)
                    };
                    Check(names.Add(entry.Name) && entry.Size >= 0 && entry.Offset >= 0 &&
                          entry.Offset <= input.Length - entry.Size, "资源索引损坏或重复。");
                    result.Add(entry);
                }
                long tableEnd = input.Position;
                Check(result.All(e => e.Size == 0 || e.Offset >= tableEnd), "索引与资源重叠。");
            }
            return result;
        }

        private static byte[] Attach(byte[] data)
        {
            string source = Utf8.GetString(data);
            string nl = source.Contains("\r\n") ? "\r\n" : "\n";
            string head = "[gd_scene load_steps=615 format=2]";
            Check(source.StartsWith(head, StringComparison.Ordinal)
                && Regex.Matches(source, @"(?m)^\[ext_resource ").Count == 312
                && Regex.Matches(source, @"(?m)^\[sub_resource ").Count == 302
                && !source.Contains("Mod_" + Manager), "原版主场景结构不匹配。");
            int nodesEnd = source.IndexOf("[connection ", StringComparison.Ordinal);
            int resourcesEnd = source.IndexOf("[sub_resource ", StringComparison.Ordinal);
            Check(resourcesEnd > 0 && nodesEnd > resourcesEnd, "找不到主场景入口。");
            source = source.Insert(nodesEnd,
                "[node name=\"Mod_" + Manager + "\" type=\"Node\" parent=\".\"]" + nl +
                "script = ExtResource( 313 )" + nl + nl);
            source = source.Insert(resourcesEnd, "[ext_resource path=\"" + Market +
                "market_runtime.gd\" type=\"Script\" id=313]" + nl + nl);
            source = head.Replace("615", "616") + source.Substring(head.Length);
            return Utf8.GetBytes(source);
        }

        internal static SortedDictionary<string, byte[]> Resources(IEnumerable<Mod> packages)
        {
            var files = new SortedDictionary<string, byte[]>(StringComparer.Ordinal);
            var embedded = new List<object>();
            foreach (var mod in packages.OrderBy(m => m.Order).ThenBy(m => m.Id, StringComparer.Ordinal))
            {
                foreach (var file in mod.Files) files.Add(file.Key, file.Value);
                embedded.Add(new {
                    id = mod.Id, name = mod.Label, version = mod.Version, entrypoint = mod.Entry,
                    builtin = false, fingerprint = mod.Fingerprint
                });
            }
            foreach (string name in new[] { "market_runtime.gd", "market_store.gd", "market_maintenance.gd", "market_cache.gd", "market_transfer.gd", "market_order.gd", "market_ui.gd", "market_widgets.gd", "market_dialog.gd" })
            using (var data = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
            {
                Check(data != null && data.Length > 0, "缺少市场组件 " + name);
                using (var buffer = new MemoryStream())
                {
                    data.CopyTo(buffer);
                    files.Add(Market + name, buffer.ToArray());
                }
            }
            files.Add(Market + "embedded.json", Utf8.GetBytes(new JavaScriptSerializer().Serialize(embedded)));
            return files;
        }

        // 仅处理经过完整 SHA-256 比对的原版。扩展索引挤占的少量数据迁到尾部。
        internal static string Compose(string original, string output, IEnumerable<Mod> mods)
        {
            var additions = Resources(mods);
            using (var input = File.OpenRead(original))
            using (var target = new FileStream(output, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None))
            {
                using (var sha = new SHA256CryptoServiceProvider())
                    Check(Hex(sha.ComputeHash(input)) == Original, "原版备份校验失败。");
                var entries = Index(input);
                long end = input.Position + additions.Keys.Sum(k => 36 + ((Utf8.GetByteCount(k) + 3) & ~3));
                var scene = entries.Single(e => e.Name == Scene);
                byte[] patched = Attach(scene.Get(input));
                input.Position = 0;
                input.CopyTo(target);
                foreach (var entry in entries.Where(e => e.Size > 0 && e.Offset < end))
                    entry.Append(target, entry.Get(input));
                foreach (var item in additions)
                {
                    var extra = new Entry { Name = item.Key };
                    extra.Append(target, item.Value);
                    entries.Add(extra);
                }
                scene.Append(target, patched);
                target.Position = 84;
                using (var writer = new BinaryWriter(target, Utf8, true))
                {
                    writer.Write(entries.Count);
                    foreach (var entry in entries) entry.Write(writer);
                }
                Check(target.Position == end, "资源索引大小错误。");
                target.Flush(true);
                var result = Index(target);
                Check(result.Count == entries.Count, "资源数校验失败。");
                using (var md5 = MD5.Create())
                for (int i = 0; i < result.Count; i++)
                {
                    Entry e = result[i];
                    Check(e.Name == entries[i].Name && e.Digest.SequenceEqual(entries[i].Digest)
                        && md5.ComputeHash(e.Get(target)).SequenceEqual(e.Digest),
                        "写入校验失败：" + e.Name);
                }
                target.Position = 0;
                using (var sha = new SHA256CryptoServiceProvider()) return Hex(sha.ComputeHash(target));
            }
        }
    }
}
