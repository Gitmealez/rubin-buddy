// A small strict JSON reader/writer.
//
// Why not JavaScriptSerializer: settings.json belongs to the user, and a merge
// must hand back exactly what it was given apart from Rick's own entries. This
// keeps key order, keeps every number's original spelling, and writes the
// two-space layout Python's json.dump(indent=2) uses. It also loads nothing
// beyond mscorlib, which keeps `rick.exe --hook` quick to start.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace Rick
{
    /// A JSON object that remembers key order.
    internal sealed class JObject
    {
        private readonly List<string> keys = new List<string>();
        private readonly Dictionary<string, object> map = new Dictionary<string, object>(StringComparer.Ordinal);

        public IList<string> Keys { get { return keys; } }
        public int Count { get { return keys.Count; } }
        public bool Has(string key) { return map.ContainsKey(key); }

        public object Get(string key)
        {
            object value;
            return map.TryGetValue(key, out value) ? value : null;
        }

        public void Set(string key, object value)
        {
            if (!map.ContainsKey(key)) keys.Add(key);
            map[key] = value;
        }

        public void Remove(string key)
        {
            if (map.Remove(key)) keys.Remove(key);
        }

        public string GetString(string key) { return Get(key) as string; }

        public bool TryGetNumber(string key, out double value)
        {
            JNumber number = Get(key) as JNumber;
            value = number == null ? 0 : number.Value;
            return number != null;
        }

        /// A shallow copy, same key order.
        public JObject Copy()
        {
            JObject copy = new JObject();
            foreach (string key in keys) copy.Set(key, map[key]);
            return copy;
        }
    }

    /// A number exactly as written, so a round trip never respells it.
    internal sealed class JNumber
    {
        public readonly string Raw;

        public JNumber(string raw) { Raw = raw; }
        public JNumber(double value) { Raw = Json.FormatDouble(value); }
        public JNumber(long value) { Raw = value.ToString(CultureInfo.InvariantCulture); }

        public double Value
        {
            get
            {
                double d;
                return double.TryParse(Raw, NumberStyles.Float, CultureInfo.InvariantCulture, out d) ? d : 0;
            }
        }

        /// Python's isinstance(x, int): written without a fraction or exponent.
        public bool IsInteger
        {
            get { return Raw.IndexOf('.') < 0 && Raw.IndexOf('e') < 0 && Raw.IndexOf('E') < 0; }
        }
    }

    internal static class Json
    {
        /// Arrays come back as List&lt;object&gt;, objects as JObject, numbers as
        /// JNumber, plus string, bool and null. Throws FormatException.
        public static object Parse(string text)
        {
            Parser parser = new Parser(text);
            parser.SkipWhitespace();
            object value = parser.Value(0);
            parser.SkipWhitespace();
            if (parser.Position != text.Length) throw new FormatException("Extra data after the JSON value");
            return value;
        }

        public static string FormatDouble(double value)
        {
            if (double.IsNaN(value) || double.IsInfinity(value)) return "null";
            string text = value.ToString("R", CultureInfo.InvariantCulture);
            // Python writes floats with a fraction (1764945600.0); keep that shape.
            if (text.IndexOf('.') < 0 && text.IndexOf('E') < 0 && text.IndexOf('e') < 0) text += ".0";
            return text;
        }

        /// pretty: json.dump(indent=2). Otherwise json.dump's default
        /// separators (", " and ": "). ascii: escape everything past 0x7F.
        public static string Write(object value, bool pretty, bool ascii)
        {
            StringBuilder sb = new StringBuilder();
            WriteValue(sb, value, pretty, ascii, 0);
            return sb.ToString();
        }

        private static void Indent(StringBuilder sb, int level)
        {
            sb.Append('\n');
            sb.Append(' ', level * 2);
        }

        private static void WriteValue(StringBuilder sb, object value, bool pretty, bool ascii, int level)
        {
            if (value == null) { sb.Append("null"); return; }
            if (value is bool) { sb.Append((bool)value ? "true" : "false"); return; }
            string s = value as string;
            if (s != null) { WriteString(sb, s, ascii); return; }
            JNumber number = value as JNumber;
            if (number != null) { sb.Append(number.Raw); return; }
            if (value is int || value is long)
            {
                sb.Append(Convert.ToInt64(value).ToString(CultureInfo.InvariantCulture));
                return;
            }
            if (value is double) { sb.Append(FormatDouble((double)value)); return; }

            JObject obj = value as JObject;
            if (obj != null)
            {
                if (obj.Count == 0) { sb.Append("{}"); return; }
                sb.Append('{');
                bool first = true;
                foreach (string key in obj.Keys)
                {
                    if (!first) sb.Append(pretty ? "," : ", ");
                    first = false;
                    if (pretty) Indent(sb, level + 1);
                    WriteString(sb, key, ascii);
                    sb.Append(": ");
                    WriteValue(sb, obj.Get(key), pretty, ascii, level + 1);
                }
                if (pretty) Indent(sb, level);
                sb.Append('}');
                return;
            }

            System.Collections.IList list = value as System.Collections.IList;
            if (list != null)
            {
                if (list.Count == 0) { sb.Append("[]"); return; }
                sb.Append('[');
                for (int i = 0; i < list.Count; i++)
                {
                    if (i > 0) sb.Append(pretty ? "," : ", ");
                    if (pretty) Indent(sb, level + 1);
                    WriteValue(sb, list[i], pretty, ascii, level + 1);
                }
                if (pretty) Indent(sb, level);
                sb.Append(']');
                return;
            }
            WriteString(sb, value.ToString(), ascii);
        }

        private static void WriteString(StringBuilder sb, string s, bool ascii)
        {
            sb.Append('"');
            foreach (char c in s)
            {
                switch (c)
                {
                    case '"': sb.Append("\\\""); break;
                    case '\\': sb.Append("\\\\"); break;
                    case '\n': sb.Append("\\n"); break;
                    case '\r': sb.Append("\\r"); break;
                    case '\t': sb.Append("\\t"); break;
                    case '\b': sb.Append("\\b"); break;
                    case '\f': sb.Append("\\f"); break;
                    default:
                        if (c < 0x20 || (ascii && c > 0x7E))
                            sb.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                        else
                            sb.Append(c);
                        break;
                }
            }
            sb.Append('"');
        }

        /// Python-style equality: objects compare without regard to key order,
        /// lists in order, numbers by value.
        public static bool DeepEquals(object a, object b)
        {
            if (a == null || b == null) return a == null && b == null;
            JNumber na = a as JNumber, nb = b as JNumber;
            if (na != null || nb != null)
                return na != null && nb != null && (na.Raw == nb.Raw || na.Value == nb.Value);
            JObject oa = a as JObject, ob = b as JObject;
            if (oa != null || ob != null)
            {
                if (oa == null || ob == null || oa.Count != ob.Count) return false;
                foreach (string key in oa.Keys)
                {
                    if (!ob.Has(key) || !DeepEquals(oa.Get(key), ob.Get(key))) return false;
                }
                return true;
            }
            System.Collections.IList la = a as System.Collections.IList, lb = b as System.Collections.IList;
            if (la != null || lb != null)
            {
                if (la == null || lb == null || la.Count != lb.Count) return false;
                for (int i = 0; i < la.Count; i++)
                {
                    if (!DeepEquals(la[i], lb[i])) return false;
                }
                return true;
            }
            return a.Equals(b);
        }

        private sealed class Parser
        {
            // Deep enough for any real settings file; shallow enough that a
            // hostile payload can't overflow the stack (which .NET can't catch).
            private const int MaxDepth = 200;
            private readonly string s;
            public int Position;

            public Parser(string text) { s = text; }

            private FormatException Error(string what)
            {
                return new FormatException(what + " at character " + Position);
            }

            public void SkipWhitespace()
            {
                while (Position < s.Length)
                {
                    char c = s[Position];
                    if (c == ' ' || c == '\t' || c == '\n' || c == '\r') Position++;
                    else break;
                }
            }

            public object Value(int depth)
            {
                if (depth > MaxDepth) throw Error("Nested too deeply");
                if (Position >= s.Length) throw Error("Unexpected end");
                char c = s[Position];
                switch (c)
                {
                    case '{': return ParseObject(depth);
                    case '[': return ParseArray(depth);
                    case '"': return ParseString();
                    case 't': Literal("true"); return true;
                    case 'f': Literal("false"); return false;
                    case 'n': Literal("null"); return null;
                }
                if (c == '-' || (c >= '0' && c <= '9')) return ParseNumber();
                throw Error("Unexpected character");
            }

            private void Literal(string word)
            {
                if (string.CompareOrdinal(s, Position, word, 0, word.Length) != 0) throw Error("Bad literal");
                Position += word.Length;
            }

            private JObject ParseObject(int depth)
            {
                JObject obj = new JObject();
                Position++;
                SkipWhitespace();
                if (Position < s.Length && s[Position] == '}') { Position++; return obj; }
                while (true)
                {
                    SkipWhitespace();
                    if (Position >= s.Length || s[Position] != '"') throw Error("Expected a key");
                    string key = ParseString();
                    SkipWhitespace();
                    if (Position >= s.Length || s[Position] != ':') throw Error("Expected ':'");
                    Position++;
                    SkipWhitespace();
                    obj.Set(key, Value(depth + 1));
                    SkipWhitespace();
                    if (Position >= s.Length) throw Error("Unterminated object");
                    char c = s[Position++];
                    if (c == '}') return obj;
                    if (c != ',') throw Error("Expected ',' or '}'");
                }
            }

            private List<object> ParseArray(int depth)
            {
                List<object> list = new List<object>();
                Position++;
                SkipWhitespace();
                if (Position < s.Length && s[Position] == ']') { Position++; return list; }
                while (true)
                {
                    SkipWhitespace();
                    list.Add(Value(depth + 1));
                    SkipWhitespace();
                    if (Position >= s.Length) throw Error("Unterminated array");
                    char c = s[Position++];
                    if (c == ']') return list;
                    if (c != ',') throw Error("Expected ',' or ']'");
                }
            }

            private string ParseString()
            {
                Position++;  // opening quote
                StringBuilder sb = null;
                int start = Position;
                while (true)
                {
                    if (Position >= s.Length) throw Error("Unterminated string");
                    char c = s[Position];
                    if (c == '"')
                    {
                        string tail = s.Substring(start, Position - start);
                        Position++;
                        return sb == null ? tail : sb.Append(tail).ToString();
                    }
                    if (c < 0x20) throw Error("Control character in string");
                    if (c != '\\') { Position++; continue; }

                    if (sb == null) sb = new StringBuilder();
                    sb.Append(s, start, Position - start);
                    Position++;
                    if (Position >= s.Length) throw Error("Unterminated escape");
                    char e = s[Position++];
                    switch (e)
                    {
                        case '"': sb.Append('"'); break;
                        case '\\': sb.Append('\\'); break;
                        case '/': sb.Append('/'); break;
                        case 'b': sb.Append('\b'); break;
                        case 'f': sb.Append('\f'); break;
                        case 'n': sb.Append('\n'); break;
                        case 'r': sb.Append('\r'); break;
                        case 't': sb.Append('\t'); break;
                        case 'u':
                            if (Position + 4 > s.Length) throw Error("Short \\u escape");
                            int code;
                            if (!int.TryParse(s.Substring(Position, 4), NumberStyles.AllowHexSpecifier,
                                    CultureInfo.InvariantCulture, out code))
                                throw Error("Bad \\u escape");
                            sb.Append((char)code);
                            Position += 4;
                            break;
                        default:
                            throw Error("Bad escape");
                    }
                    start = Position;
                }
            }

            private JNumber ParseNumber()
            {
                int start = Position;
                if (s[Position] == '-') Position++;
                if (Position >= s.Length) throw Error("Bad number");
                if (s[Position] == '0') Position++;
                else if (s[Position] >= '1' && s[Position] <= '9') Digits();
                else throw Error("Bad number");
                if (Position < s.Length && s[Position] == '.')
                {
                    Position++;
                    if (Position >= s.Length || s[Position] < '0' || s[Position] > '9') throw Error("Bad fraction");
                    Digits();
                }
                if (Position < s.Length && (s[Position] == 'e' || s[Position] == 'E'))
                {
                    Position++;
                    if (Position < s.Length && (s[Position] == '+' || s[Position] == '-')) Position++;
                    if (Position >= s.Length || s[Position] < '0' || s[Position] > '9') throw Error("Bad exponent");
                    Digits();
                }
                return new JNumber(s.Substring(start, Position - start));
            }

            private void Digits()
            {
                while (Position < s.Length && s[Position] >= '0' && s[Position] <= '9') Position++;
            }
        }
    }
}
