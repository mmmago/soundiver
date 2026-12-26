// The little JSON that Soundiver and its extension say to each other: read whole, kept in order when it's written.
#pragma once

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <utility>
#include <vector>

struct Json {
    enum Kind { Null, Boolean, Number, String, Array, Object } kind = Null;
    /// 0 or 1 for a boolean.
    double value = 0;
    std::string text;
    std::vector<Json> items;
    std::vector<std::pair<std::string, Json>> members;

    Json() = default;
    Json(bool on) : kind(Boolean), value(on) {}
    Json(double number) : kind(Number), value(number) {}
    Json(int number) : kind(Number), value(number) {}
    Json(std::string string) : kind(String), text(std::move(string)) {}
    Json(const char *string) : kind(String), text(string) {}
    static Json array() { Json json; json.kind = Array; return json; }
    static Json object() { Json json; json.kind = Object; return json; }

    void add(Json item) { items.push_back(std::move(item)); }
    void set(const char *name, Json item) { members.emplace_back(name, std::move(item)); }

    const Json *find(const char *name, Kind kind) const {
        for (auto &member : members) if (member.first == name) return member.second.kind == kind ? &member.second : nullptr;
        return nullptr;
    }
    /// A number or a boolean.
    const Json *number(const char *name) const {
        const Json *found = find(name, Number);
        return found ? found : find(name, Boolean);
    }

    std::string written() const {
        std::string out;
        write(out);
        return out;
    }

    static bool parse(const std::string &source, Json &out) {
        Reader reader{source.c_str(), source.c_str() + source.size()};
        if (!reader.read(out, 0)) return false;
        reader.skip();
        return reader.at == reader.end;
    }

private:
    static void quote(std::string &out, const std::string &string) {
        out += '"';
        for (unsigned char c : string) {
            if (c == '"' || c == '\\') { out += '\\'; out += static_cast<char>(c); }
            else if (c < 0x20) { char code[8]; snprintf(code, sizeof(code), "\\u%04x", c); out += code; }
            else out += static_cast<char>(c);
        }
        out += '"';
    }

    void write(std::string &out) const {
        switch (kind) {
        case Null: out += "null"; break;
        case Boolean: out += value ? "true" : "false"; break;
        case Number: {
            char number[40];
            snprintf(number, sizeof(number), "%.17g", std::isfinite(value) ? value : 0.0);
            // Whatever the language of the host, which may write "0,5".
            for (char *c = number; *c; ++c) if (*c == ',') *c = '.';
            out += number;
            break;
        }
        case String: quote(out, text); break;
        case Array:
            out += '[';
            for (size_t i = 0; i < items.size(); ++i) { if (i) out += ','; items[i].write(out); }
            out += ']';
            break;
        case Object:
            out += '{';
            for (size_t i = 0; i < members.size(); ++i) { if (i) out += ','; quote(out, members[i].first); out += ':'; members[i].second.write(out); }
            out += '}';
            break;
        }
    }

    struct Reader {
        const char *at, *end;

        void skip() { while (at < end && (*at == ' ' || *at == '\t' || *at == '\r' || *at == '\n')) ++at; }
        bool take(char c) { skip(); if (at < end && *at == c) { ++at; return true; } return false; }
        bool word(const char *expected) {
            const char *from = at;
            for (; *expected; ++expected, ++at) if (at >= end || *at != *expected) { at = from; return false; }
            return true;
        }

        bool read(Json &out, int depth) {
            if (depth > 64) return false;
            skip();
            if (at >= end) return false;
            switch (*at) {
            case '{':
                ++at;
                out = Json::object();
                if (take('}')) return true;
                do {
                    std::string name;
                    Json item;
                    skip();
                    if (!string(name) || !take(':') || !read(item, depth + 1)) return false;
                    out.members.emplace_back(std::move(name), std::move(item));
                } while (take(','));
                return take('}');
            case '[':
                ++at;
                out = Json::array();
                if (take(']')) return true;
                do {
                    Json item;
                    if (!read(item, depth + 1)) return false;
                    out.items.push_back(std::move(item));
                } while (take(','));
                return take(']');
            case '"': out = Json(std::string()); return string(out.text);
            case 't': out = Json(true); return word("true");
            case 'f': out = Json(false); return word("false");
            case 'n': out = Json(); return word("null");
            default: return number(out);
            }
        }

        /// By hand: `strtod` follows the language of the host too.
        bool number(Json &out) {
            bool isNegative = *at == '-';
            if (isNegative) ++at;
            double value = 0;
            int exponent = 0, digits = 0;
            for (; at < end && *at >= '0' && *at <= '9'; ++at, ++digits) value = value * 10 + (*at - '0');
            if (at < end && *at == '.') for (++at; at < end && *at >= '0' && *at <= '9'; ++at, ++digits, --exponent) value = value * 10 + (*at - '0');
            if (!digits) return false;
            if (at < end && (*at == 'e' || *at == 'E')) {
                ++at;
                bool isDown = at < end && *at == '-';
                if (at < end && (*at == '-' || *at == '+')) ++at;
                int power = 0, count = 0;
                for (; at < end && *at >= '0' && *at <= '9'; ++at, ++count) power = power < 1000 ? power * 10 + (*at - '0') : power;
                if (!count) return false;
                exponent += isDown ? -power : power;
            }
            value = exponent < 0 ? value / std::pow(10.0, -exponent) : value * std::pow(10.0, exponent);
            out = Json(isNegative ? -value : value);
            return true;
        }

        bool hex(unsigned &out) {
            out = 0;
            for (int i = 0; i < 4; ++i, ++at) {
                if (at >= end) return false;
                char c = *at;
                int digit = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
                if (digit < 0) return false;
                out = out * 16 + static_cast<unsigned>(digit);
            }
            return true;
        }

        bool string(std::string &out) {
            if (at >= end || *at != '"') return false;
            for (++at; at < end && *at != '"';) {
                if (*at != '\\') { out += *at++; continue; }
                if (++at >= end) return false;
                char c = *at++;
                switch (c) {
                case 'n': out += '\n'; break;
                case 't': out += '\t'; break;
                case 'r': out += '\r'; break;
                case 'b': out += '\b'; break;
                case 'f': out += '\f'; break;
                case 'u': {
                    unsigned code = 0, low = 0;
                    if (!hex(code)) return false;
                    if (code >= 0xD800 && code < 0xDC00) {
                        if (!word("\\u") || !hex(low) || low < 0xDC00 || low > 0xDFFF) return false;
                        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
                    }
                    if (code < 0x80) out += static_cast<char>(code);
                    else if (code < 0x800) { out += static_cast<char>(0xC0 | code >> 6); out += static_cast<char>(0x80 | (code & 0x3F)); }
                    else if (code < 0x10000) { out += static_cast<char>(0xE0 | code >> 12); out += static_cast<char>(0x80 | (code >> 6 & 0x3F)); out += static_cast<char>(0x80 | (code & 0x3F)); }
                    else { out += static_cast<char>(0xF0 | code >> 18); out += static_cast<char>(0x80 | (code >> 12 & 0x3F)); out += static_cast<char>(0x80 | (code >> 6 & 0x3F)); out += static_cast<char>(0x80 | (code & 0x3F)); }
                    break;
                }
                case '"': case '\\': case '/': out += c; break;
                default: return false;
                }
            }
            if (at >= end) return false;
            ++at;
            return true;
        }
    };
};
