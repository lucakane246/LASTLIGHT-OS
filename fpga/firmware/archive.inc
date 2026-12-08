// The LLCARD01 partition uses fixed-size, sector-aligned tables and raw payloads.
enum { CARD_PAGE_ITEMS = 8, CARD_RECORD_SIZE = 128, CARD_LABEL_SIZE = 110 };
static struct {
    uint32_t base, limit, folders, documents, images;
    uint32_t folder, child, member, record, index, data;
    bool ready, folder_counts;
} card;

static void card_mount(void)
{
    card.ready = false;
    if (!card.base || !read_sector(card.base))
        return;
    const char magic[] = "LLCARD01";
    for (unsigned i = 0; i < sizeof magic - 1; ++i)
        if (sector[i] != magic[i])
            return;
    if (le32(sector + 8) != card.limit - card.base)
        return;
    card.folders = le32(sector + 12);
    card.documents = le32(sector + 16);
    card.folder = le32(sector + 20);
    card.child = le32(sector + 24);
    card.member = le32(sector + 28);
    card.record = le32(sector + 32);
    card.index = le32(sector + 36);
    card.data = le32(sector + 40);
    card.images = le32(sector + 44);
    card.folder_counts = le32(sector + 48) == 0x4f434c4c && le32(sector + 52) == 0x31544e55;
    if (card.folders > 10000 || !card.documents || card.documents > 4000000 ||
        card.images > card.documents || card.folder != card.base + 81 ||
        card.child < card.folder || card.child - card.folder < (card.folders + 4) / 4 ||
        card.member < card.child || card.member - card.child < (card.folders + 127) / 128 ||
        card.record < card.member || card.index < card.record ||
        card.index - card.record < (card.documents + 3) / 4 || card.data < card.index ||
        card.data - card.index < (card.documents + 7) / 8 || card.data >= card.limit)
        return;
    card.ready = true;
}

static const uint8_t *card_table(uint32_t base, uint32_t limit, uint32_t index, unsigned stride)
{
    unsigned per_sector = SECTOR_SIZE / stride;
    if (base >= limit || index / per_sector >= limit - base ||
        !read_sector(base + index / per_sector))
        return 0;
    return sector + index % per_sector * stride;
}

static void card_label(char *out, const uint8_t *input, unsigned cap)
{
    unsigned i = 0;
    for (; i < cap && input[i]; ++i)
        out[i] = input[i] >= 32 && input[i] <= 126 ? input[i] : '?';
    out[i] = 0;
}

static void card_error(void)
{
    say("\nArchive read failed. Reopen Library to remount.\n");
    card.ready = false;
    mounted = false;
    back();
}

struct card_document {
    uint32_t lba, size;
    uint16_t offset, width, height, stride;
    uint8_t image_flags;
    char title[CARD_LABEL_SIZE + 1];
};

static bool card_document(uint32_t id, struct card_document *doc)
{
    if (!id || id > card.documents)
        return false;
    const uint8_t *entry = card_table(card.record, card.index, id - 1, CARD_RECORD_SIZE);
    if (!entry || le32(entry + 14) != id)
        return false;
    doc->lba = le32(entry);
    doc->size = le32(entry + 4);
    doc->offset = le16(entry + 8);
    doc->width = le16(entry + 10);
    doc->height = le16(entry + 12);
    doc->stride = 0;
    doc->image_flags = 0;
    card_label(doc->title, entry + 18, CARD_LABEL_SIZE);
    if (doc->lba < card.data || doc->lba >= card.limit || doc->offset >= SECTOR_SIZE ||
        doc->size > 0x40000000 ||
        ((doc->size + doc->offset + 511) >> 9) > card.limit - doc->lba)
        return false;
    return !doc->width ? !doc->height :
        doc->width <= 288 && doc->height <= 112 && doc->size == doc->width * doc->height;
}

static int card_doc_byte(const struct card_document *doc, uint32_t at)
{
    at += doc->offset;
    if (!read_sector(doc->lba + (at >> 9)))
        return -1;
    return sector[at & 511];
}

// Preserve the original UTF-8 on the card. Render common punctuation and
// collapse unsupported codepoints to a single character on the ASCII console.
static int card_doc_char(const struct card_document *doc, uint32_t *next)
{
    int lead = card_doc_byte(doc, (*next)++);
    if (lead < 0 || lead < 128)
        return lead;
    unsigned remaining = lead >= 0xf0 ? 3 : lead >= 0xe0 ? 2 : lead >= 0xc0 ? 1 : 0;
    unsigned code = lead & ((1u << (6 - remaining)) - 1);
    for (unsigned i = 0; i < remaining && *next < doc->size; ++i) {
        int continuation = card_doc_byte(doc, *next);
        if (continuation < 0)
            return -1;
        if ((continuation & 0xc0) != 0x80)
            return '?';
        ++*next;
        code = (code << 6) | (continuation & 63);
    }
    if (code >= 0x2010 && code <= 0x2015)
        return '-';
    if (code >= 0x2018 && code <= 0x201b)
        return '\'';
    if (code >= 0x201c && code <= 0x201f)
        return '"';
    return code == 0xa0 ? ' ' : '?';
}

static bool card_text_page(const struct card_document *doc, uint32_t *at, bool display)
{
    unsigned line = 0, col = 0;
    while (*at < doc->size && line < PAGE_LINES) {
        uint32_t next = *at;
        int c = card_doc_char(doc, &next);
        if (c < 0)
            return false;
        if (col == TEXT_COLUMNS && c != '\r' && c != '\n') {
            if (display)
                put('\n');
            col = 0;
            if (++line == PAGE_LINES)
                return true;
        }
        *at = next;
        if (c == '\r' || c == '\n') {
            if (c == '\r' && *at < doc->size && card_doc_byte(doc, *at) == '\n')
                ++*at;
            if (display)
                put('\n');
            col = 0;
            ++line;
        } else {
            if (display)
                put(c == '\t' ? ' ' : c >= 32 && c <= 126 ? c : '.');
            ++col;
        }
    }
    return true;
}

static int card_find(const struct card_document *doc, const char *query, uint32_t *position)
{
    if (!*query)
        return 0;
    uint32_t offset = *position, line_start = offset, candidate_line = offset;
    unsigned match = 0;
    while (offset < doc->size) {
        int c = card_doc_char(doc, &offset);
        if (c < 0)
            return -1;
        if (c == '\n' || c == '\r')
            line_start = offset;
        c = lower(c);
        if (c != lower(query[match]))
            match = 0;
        if (c == lower(query[match])) {
            if (!match)
                candidate_line = line_start;
            if (!query[++match]) {
                *position = candidate_line;
                return 1;
            }
        }
    }
    return 0;
}

static void card_text(const struct card_document *doc)
{
    enum { SAVED_PAGES = 64 };
    uint32_t pages[SAVED_PAGES] = {0};
    unsigned page = 0, oldest = 0;
    uint32_t origin = 0;
    for (;;) {
        screen_start();
        for (unsigned i = 0; i < 68 && doc->title[i]; ++i)
            put(doc->title[i]);
        say(screen_rule);
        uint32_t next = pages[page % SAVED_PAGES];
        if (!card_text_page(doc, &next, true)) {
            card_error();
            return;
        }
        say("\n\n");
        number(page + 1);
        say(" | ");
        page_keys(page != 0, next < doc->size, true);
        say("/ find | Esc results\n");
        for (;;) {
            uint8_t k = lower(key());
            if (k == 27 || k == 'q')
                return;
            if (k == '/') {
                char query[48];
                say("Find text from this page: ");
                if (edit_line(query, sizeof query)) {
                    uint32_t position = pages[page % SAVED_PAGES];
                    int result = card_find(doc, query, &position);
                    if (result < 0) {
                        card_error();
                        return;
                    }
                    if (result > 0) {
                        origin = pages[0] = position;
                        page = oldest = 0;
                    } else {
                        say("No match.\n");
                        back();
                    }
                }
                break;
            }
            if (k == 'r') {
                page = oldest = pages[0] = 0;
                origin = 0;
                break;
            }
            if (next < doc->size && (k == DOWN || k == RIGHT || k == 'n' || k == ' ' || k == 13)) {
                pages[++page % SAVED_PAGES] = next;
                if (page - oldest == SAVED_PAGES)
                    ++oldest;
                break;
            }
            if (page && (k == UP || k == LEFT || k == 'p')) {
                --page;
                if (page < oldest) {
                    uint32_t restart = origin;
                    for (unsigned index = 0; index < page; ++index)
                        if (!card_text_page(doc, &restart, false)) {
                            card_error();
                            return;
                        }
                    pages[page % SAVED_PAGES] = restart;
                    oldest = page;
                }
                break;
            }
        }
    }
}

enum {
    IMAGE_WIDTH = 288, IMAGE_HEIGHT = 128, IMAGE_SCALE = 256,
    IMAGE_SHEET = 1, IMAGE_16_SHADES = 2, IMAGE_WORLD = 4
};
static const uint8_t image_gray[128] = {
    ['.'] = 1, [','] = 1, [':'] = 2, [';'] = 3, ['i'] = 4, ['r'] = 4,
    ['s'] = 5, ['X'] = 6, ['A'] = 6, ['2'] = 7, ['5'] = 8, ['3'] = 9,
    ['h'] = 9, ['M'] = 10, ['H'] = 11, ['G'] = 11, ['S'] = 12,
    ['#'] = 13, ['9'] = 14, ['B'] = 14, ['&'] = 15, ['@'] = 15,
};

// LLDETAIL stores independently addressable grayscale image rows. Zoom
// reads the detailed pixels from SD instead of enlarging the catalog image.
static bool card_detail(uint32_t id, struct card_document *doc)
{
    if (!detail_base || !read_sector(detail_base))
        return false;
    if (le32(sector) != 0x45444c4c || le32(sector + 4) != 0x4c494154 ||
        le32(sector + 8) != detail_limit - detail_base || le32(sector + 16) != 1)
        return false;
    uint32_t count = le32(sector + 12), data = le32(sector + 20);
    if (!count || count > 10000 || data != 1 + (count + 31) / 32 ||
        data >= detail_limit - detail_base)
        return false;

    uint32_t left = 0, right = count;
    while (left < right) {
        uint32_t middle = left + (right - left) / 2;
        const uint8_t *entry = card_table(detail_base + 1, detail_base + data, middle, 16);
        if (!entry)
            return false;
        uint32_t found = le32(entry);
        if (found < id) {
            left = middle + 1;
        } else if (found > id) {
            right = middle;
        } else {
            unsigned width = le16(entry + 4), height = le16(entry + 6);
            unsigned stride = le16(entry + 12), flags = le16(entry + 14);
            unsigned group = flags & IMAGE_16_SHADES ? 2 : 4;
            uint32_t first = le32(entry + 8);
            if (!width || !height || width > 8192 || height > 8192 || flags > 7 ||
                stride != (width + group - 1) / group || first < data || first >= detail_limit - detail_base ||
                (stride * height + 511) / 512 > detail_limit - detail_base - first)
                return false;
            doc->lba = detail_base + first;
            doc->size = stride * height;
            doc->offset = 0;
            doc->width = width;
            doc->height = height;
            doc->stride = stride;
            doc->image_flags = flags;
            return true;
        }
    }
    return false;
}

static int card_shade(const struct card_document *doc, unsigned row, unsigned col)
{
    if (doc->stride) {
        bool full_shade = doc->image_flags & IMAGE_16_SHADES;
        int byte = card_doc_byte(doc, row * doc->stride + (full_shade ? col / 2 : col / 4));
        if (byte < 0)
            return -1;
        if (full_shade)
            return col & 1 ? byte & 15 : byte >> 4;
        return ((byte >> ((3 - (col & 3)) * 2)) & 3) * 5;
    }
    int sample = card_doc_byte(doc, row * doc->width + col);
    return sample < 0 ? -1 : sample < 128 ? image_gray[sample] : 0;
}

static bool card_bitmap(const struct card_document *doc, int x, int y, unsigned scale)
{
    int16_t columns[IMAGE_WIDTH];
    for (int col = 0; col < IMAGE_WIDTH; ++col) {
        int source = x + ((col - IMAGE_WIDTH / 2) * IMAGE_SCALE) / (int)scale;
        columns[col] = source >= 0 && source < doc->width ? source : -1;
    }

    // The same packed pixels feed the HDMI framebuffer and the desktop
    // preview. Once a frame starts, complete it even if the card goes away.
    bool readable = true;
    put(18);
    for (int row = 0; row < IMAGE_HEIGHT; ++row) {
        int source = y + ((row - IMAGE_HEIGHT / 2) * IMAGE_SCALE) / (int)scale;
        bool row_visible = source >= 0 && source < doc->height;
        uint8_t pair = 0;
        for (unsigned col = 0; col < IMAGE_WIDTH; ++col) {
            int shade = 0;
            if (readable && row_visible && columns[col] >= 0) {
                shade = card_shade(doc, source, columns[col]);
                if (shade < 0) {
                    readable = false;
                    shade = 0;
                }
            }
            pair = (pair << 4) | shade;
            if (col & 1)
                put(pair);
        }
    }
    return readable;
}

static bool card_ascii_detail(const struct card_document *doc, int x, int y)
{
    enum { WIDTH = 76, HEIGHT = 20 };
    int left = x - WIDTH / 2;
    int top = y - HEIGHT / 2;
    if (left < 0)
        left = 0;
    if (top < 0)
        top = 0;
    if (left + WIDTH > doc->width)
        left = doc->width > WIDTH ? doc->width - WIDTH : 0;
    if (top + HEIGHT > doc->height)
        top = doc->height > HEIGHT ? doc->height - HEIGHT : 0;

    for (int row = top; row < doc->height && row < top + HEIGHT; ++row) {
        for (int col = left; col < doc->width && col < left + WIDTH; ++col) {
            int shade = card_shade(doc, row, col);
            if (shade < 0)
                return false;
            if (doc->image_flags & IMAGE_SHEET)
                put("@#:. "[(shade + 1) / 4]);
            else
                put(" .:-=+*#%@"[shade * 9 / 15]);
        }
        put('\n');
    }
    return true;
}

static unsigned image_fit(const struct card_document *doc)
{
    unsigned width = IMAGE_WIDTH * IMAGE_SCALE / doc->width;
    unsigned height = IMAGE_HEIGHT * IMAGE_SCALE / doc->height;
    return height < width ? height : width;
}

static bool map_location(const struct card_document *doc, int *x, int *y)
{
    char line[24];
    say("Latitude longitude, e.g. 42 -71: ");
    if (!edit_line(line, sizeof line))
        return false;
    const char *next = line;
    int latitude, longitude;
    if (!integer(&next, &latitude, 90) || !integer(&next, &longitude, 180) || *next)
        return false;
    *x = (longitude + 180) * (doc->width - 1) / 360;
    *y = (90 - latitude) * (doc->height - 1) / 180;
    return true;
}

static void card_image(uint32_t id, const struct card_document *original)
{
    struct card_document image = *original;
    const struct card_document *doc = &image;
    bool detail = card_detail(id, &image);
    bool world = image.image_flags & IMAGE_WORLD;
    int x = doc->width / 2, y = doc->height / 2;
    unsigned fit = image_fit(doc);
    unsigned reading_scale = fit < 3 * IMAGE_SCALE / 4 ? 3 * IMAGE_SCALE / 4 : fit;
    unsigned limit = detail ? IMAGE_SCALE * 2 : fit * 8;
    if (limit < fit)
        limit = fit;
    unsigned scale = image.image_flags & IMAGE_SHEET ? reading_scale : fit;
    bool ascii = false;
    for (;;) {
        screen_start();
        for (unsigned i = 0; i < 87 && doc->title[i]; ++i)
            put(doc->title[i]);
        say(screen_rule);
        number(doc->width);
        put('x');
        number(doc->height);
        say(detail ? " detail source" : " thumbnail");
        if (world) {
            say(" | World map");
            if (scale > fit) {
                say(" | Center ");
                number(90 - (y * 180 + doc->height / 2) / doc->height);
                put(' ');
                number((x * 360 + doc->width / 2) / doc->width - 180);
            }
        }
        say(scale == fit ? " | Overview" : " | Zoom ");
        if (scale != fit) {
            number(scale * 100 / IMAGE_SCALE);
            put('%');
        }
        put('\n');
        if (ascii) {
            if (!card_ascii_detail(doc, x, y)) {
                card_error();
                return;
            }
            say("\nArrows pan | A grayscale | Esc back\n");
        } else {
            say("Arrows pan | +/- zoom | D detail | R overview | A ASCII");
            if (world)
                say(" | G go to coordinates");
            say(" | Esc\n");
            bool overview = world && scale == fit;
            if (!(overview ? card_bitmap(original, original->width / 2, original->height / 2, image_fit(original))
                           : card_bitmap(doc, x, y, scale))) {
                card_error();
                return;
            }
        }

        bool redraw = false;
        while (!redraw) {
            uint8_t k = lower(key());
            int step = ascii ? 10 : (int)(72 * IMAGE_SCALE / scale) + 1;
            redraw = true;
            if (k == 27 || k == 'q')
                return;
            if (k == 'a') {
                ascii = !ascii;
            } else if (k == 'r') {
                x = doc->width / 2;
                y = doc->height / 2;
                scale = fit;
            } else if (k == 'g' && world) {
                if (map_location(doc, &x, &y))
                    scale = reading_scale;
            } else if (k == 'd') {
                scale = reading_scale;
            } else if (k == '+' && !ascii && scale < limit) {
                scale += scale / 2;
                if (scale > limit)
                    scale = limit;
            } else if (k == '-' && !ascii && scale > fit) {
                scale = scale * 2 / 3;
                if (scale < fit)
                    scale = fit;
            } else if (k == LEFT && x > 0) {
                x -= step;
                if (x < 0)
                    x = 0;
            } else if (k == RIGHT && x < doc->width - 1) {
                x += step;
                if (x >= doc->width)
                    x = doc->width - 1;
            } else if (k == UP && y > 0) {
                y -= step;
                if (y < 0)
                    y = 0;
            } else if (k == DOWN && y < doc->height - 1) {
                y += step;
                if (y >= doc->height)
                    y = doc->height - 1;
            } else {
                redraw = false;
            }
        }
    }
}

static int card_prefix(const uint8_t *stored, const char *query)
{
    while (*query) {
        int diff = *stored++ - lower(*query++);
        if (diff)
            return diff;
    }
    return 0;
}

static bool card_match_range(const char *query, uint32_t *start, uint32_t *count)
{
    uint32_t low = 0, high = card.documents;
    while (low < high) {
        uint32_t i = low + ((high - low) >> 1);
        const uint8_t *entry = card_table(card.index, card.data, i, 64);
        if (!entry)
            return false;
        if (card_prefix(entry + 4, query) < 0)
            low = i + 1;
        else
            high = i;
    }
    *start = low;
    high = card.documents;
    while (low < high) {
        uint32_t i = low + ((high - low) >> 1);
        const uint8_t *entry = card_table(card.index, card.data, i, 64);
        if (!entry)
            return false;
        if (card_prefix(entry + 4, query) <= 0)
            low = i + 1;
        else
            high = i;
    }
    *count = low - *start;
    return true;
}

static uint32_t postings_base, postings_end;

static bool card_word_range(const char *query, uint32_t *start, uint32_t *count)
{
    *count = 0;
    if (!*query || !detail_base || !read_sector(detail_base) ||
        le32(sector + 24) != 0x4f574c4c || le32(sector + 28) != 0x31534452)
        return false;
    uint32_t relative = le32(sector + 32);
    if (relative >= detail_limit - detail_base)
        return false;
    uint32_t header = detail_base + relative;
    if (!read_sector(header) || le32(sector) != 0x4f574c4c || le32(sector + 4) != 0x31534452)
        return false;
    uint32_t sectors = le32(sector + 8), words = le32(sector + 12), index = le32(sector + 16);
    uint32_t postings = le32(sector + 20), total = le32(sector + 24);
    if (sectors > detail_limit - header || words > 4000000 || index != 1 || postings >= sectors ||
        postings <= index || (words + 15) / 16 > postings - index ||
        total > 32000000 || (total + 127) / 128 > sectors - postings)
        return false;
    postings_base = header + postings;
    postings_end = header + sectors;

    uint32_t low = 0, high = words;
    while (low < high) {
        uint32_t position = low + (high - low) / 2;
        const uint8_t *row = card_table(header + index, postings_base, position, 32);
        if (!row)
            return false;
        int compare = card_prefix(row, query);
        if (!compare) {
            unsigned length = 0;
            while (length < 23 && query[length])
                ++length;
            if (row[length])
                compare = 1;
        }
        if (compare < 0)
            low = position + 1;
        else if (compare > 0)
            high = position;
        else {
            *start = le32(row + 24);
            *count = le32(row + 28);
            return *start <= total && *count <= total - *start;
        }
    }
    return true;
}

struct card_folder {
    uint32_t parent, child_at, children, member_at, members, total;
    char label[62];
};

static bool card_folder(uint32_t id, struct card_folder *folder)
{
    if (id > card.folders)
        return false;
    const uint8_t *row = card_table(card.folder, card.child, id, CARD_RECORD_SIZE);
    if (!row)
        return false;
    folder->parent = le32(row);
    folder->child_at = le32(row + 4);
    folder->children = le32(row + 8);
    folder->member_at = le32(row + 12);
    folder->members = le32(row + 16);
    folder->total = card.folder_counts ? le32(row + 124) : folder->members + folder->children;
    card_label(folder->label, row + 20, sizeof folder->label - 1);
    return folder->parent <= card.folders && folder->child_at <= card.folders &&
        folder->children <= card.folders - folder->child_at &&
        folder->members <= card.documents && folder->member_at <= 4000000;
}

static void card_library(void)
{
    uint32_t id = 0, first = 0, match_start = 0, matches = 0;
    unsigned selected = 0;
    bool searching = false, word_mode = false;
    char query[60];
    while (card.ready) {
        struct card_folder folder;
        if (!card_folder(id, &folder)) {
            card_error();
            return;
        }
        uint32_t size = searching ? matches : folder.children + folder.members;
        unsigned rows = size - first;
        if (rows > CARD_PAGE_ITEMS)
            rows = CARD_PAGE_ITEMS;
        screen(searching ? "SEARCH RESULTS" : id ? folder.label : "OFFLINE LIBRARY");
        if (!id && !searching) {
            say("  ");
            number(card.documents - card.images);
            say(" documents     |     ");
            number(card.images);
            say(" images\n\n  Library folders\n\n");
        } else {
            say("  ");
            number(size);
            say(" entries\n\n");
        }
        uint32_t entries[CARD_PAGE_ITEMS];
        for (unsigned item = 0; item < rows; ++item) {
            uint32_t position = first + item;
            char text[78];
            uint32_t items = 0;
            const uint8_t *row = 0;
            if (!searching && position < folder.children) {
                row = card_table(card.child, card.member, folder.child_at + position, 4);
                struct card_folder sub;
                if (!row || !card_folder(entries[item] = le32(row), &sub)) {
                    card_error();
                    return;
                }
                card_label(text, (const uint8_t *)sub.label, sizeof text - 1);
                items = sub.total;
            } else {
                if (word_mode)
                    row = card_table(postings_base, postings_end, match_start + position, 4);
                else if (searching)
                    row = card_table(card.index, card.data, match_start + position, 64);
                else
                    row = card_table(card.member, card.record, folder.member_at + position - folder.children, 64);
                if (!row) {
                    card_error();
                    return;
                }
                entries[item] = le32(row);
                if (!searching && row[4])
                    card_label(text, row + 4, 60);
                else {
                    struct card_document doc;
                    if (!card_document(entries[item], &doc)) {
                        card_error();
                        return;
                    }
                    card_label(text, (const uint8_t *)doc.title, sizeof text - 1);
                }
            }
            say("  ");
            put(item == selected ? 15 : 14);
            say(!searching && position < folder.children ? " + " : "   ");
            say(text);
            if (items) {
                unsigned used = 0;
                while (text[used])
                    ++used;
                for (; used < 85; ++used)
                    put(' ');
                number(items);
                say(" items");
            }
            put(17);
            put(16);
            say("\n\n");
        }
        say("  / title search | W word search | Tab library root | PgUp/PgDn | Esc back\n");
        uint8_t k = lower(key());
        if (k == '/' || k == 'w') {
            say(k == '/' ? "Title begins with: " : "Word anywhere in title: ");
            if (!edit_line(query, k == '/' ? sizeof query : 24))
                continue;
            if (k == '/' && !card_match_range(query, &match_start, &matches)) {
                card_error();
                return;
            }
            if (k == 'w' && !card_word_range(query, &match_start, &matches)) {
                say("Word index is unavailable.\n");
                back();
                continue;
            }
            word_mode = k == 'w';
            searching = true;
            first = selected = 0;
        } else if (k == 9) {
            id = first = selected = 0;
            searching = word_mode = false;
        } else if (k == 27 || k == 'q') {
            if (!searching && !id)
                return;
            if (!searching)
                id = folder.parent;
            searching = word_mode = false;
            first = selected = 0;
        } else if (rows && (k == UP || k == DOWN || k == 'j' || k == 'k')) {
            selected = (selected + (k == UP || k == 'k' ? rows - 1 : 1)) % rows;
        } else if ((k == 'n' || k == RIGHT || k == PAGE_DOWN) && first + rows < size) {
            first += CARD_PAGE_ITEMS;
            selected = 0;
        } else if ((k == 'p' || k == LEFT || k == PAGE_UP || k == 'r') && first) {
            first = k == 'r' ? 0 : first - CARD_PAGE_ITEMS;
            selected = 0;
        } else if (rows && (k == 13 || k == '\n')) {
            if (!searching && first + selected < folder.children) {
                id = entries[selected];
                first = selected = 0;
            } else {
                struct card_document doc;
                if (!card_document(entries[selected], &doc)) {
                    card_error();
                    return;
                }
                if (doc.width)
                    card_image(entries[selected], &doc);
                else
                    card_text(&doc);
            }
        }
    }
}
