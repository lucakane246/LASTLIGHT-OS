// Eight notes, each with two five-sector generations. A note is committed
// only after its data sectors are written and verified.
enum { NOTE_COUNT = 8, NOTE_BLOCKS = 4, NOTE_GENERATION = NOTE_BLOCKS + 1 };
static uint8_t note_data[NOTE_BLOCKS * SECTOR_SIZE];
static uint8_t note_block[SECTOR_SIZE];

static bool sd_write_block(uint32_t lba, const uint8_t *data)
{
    if (command(24, lba) != 0)
        goto fail;
    spi(0xff);
    spi(0xfe);
    uint16_t crc = 0;
    for (unsigned i = 0; i < SECTOR_SIZE; ++i) {
        spi(data[i]);
        crc = crc16_byte(crc, data[i]);
    }
    spi(crc >> 8);
    spi(crc);
    uint8_t response = 0xff;
    for (unsigned i = 0; i < 16 && response == 0xff; ++i)
        response = spi(0xff);
    if ((response & 31) != 5)
        goto fail;
    bool ready = false;
    for (unsigned i = 0; i < 200000; ++i) {
        if (spi(0xff) == 0xff) {
            ready = true;
            break;
        }
    }
    deselect();
    cached = false;
    if (!ready || !read_sector(lba))
        return false;
    for (unsigned i = 0; i < SECTOR_SIZE; ++i)
        if (sector[i] != data[i])
            return false;
    return true;
fail:
    deselect();
    cached = false;
    return false;
}

static void le_store(uint8_t *dst, uint32_t value, unsigned bytes)
{
    for (unsigned i = 0; i < bytes; ++i) {
        dst[i] = value;
        value >>= 8;
    }
}

struct note_version {
    uint32_t generation;
    uint16_t length, crc;
    bool valid;
};

static uint32_t note_lba(unsigned slot, unsigned bank)
{
    return card.base + 1 + (slot * 2 + bank) * NOTE_GENERATION;
}

static bool note_version(unsigned slot, unsigned bank, struct note_version *out)
{
    out->valid = false;
    if (!read_sector(note_lba(slot, bank)))
        return false;
    if (le32(sector) != 0x4e4c4c31 || le16(sector + 8) >= sizeof note_data ||
        (uint16_t)~le16(sector + 8) != le16(sector + 12))
        return true;
    uint16_t crc = 0;
    for (unsigned i = 0; i < 14; ++i)
        crc = crc16_byte(crc, sector[i]);
    if (crc == le16(sector + 14)) {
        out->generation = le32(sector + 4);
        out->length = le16(sector + 8);
        out->crc = le16(sector + 10);
        out->valid = true;
    }
    return true;
}

static bool note_load_bank(uint32_t base, const struct note_version *version)
{
    uint16_t crc = 0;
    for (unsigned i = 0; i < version->length; ++i) {
        if (!(i & 511) && !read_sector(base + 1 + (i >> 9)))
            return false;
        uint8_t c = sector[i & 511];
        crc = crc16_byte(crc, c);
        note_data[i] = c == '\n' || (c >= 32 && c <= 126) ? c : '?';
    }
    note_data[version->length] = 0;
    return crc == version->crc;
}

static bool note_open(unsigned slot, unsigned *bank, uint32_t *generation, unsigned *length)
{
    struct note_version versions[2];
    if (!note_version(slot, 0, &versions[0]) || !note_version(slot, 1, &versions[1]))
        return false;
    unsigned preferred = versions[1].valid && (!versions[0].valid ||
        (int32_t)(versions[1].generation - versions[0].generation) > 0);
    for (unsigned attempt = 0; attempt < 2; ++attempt) {
        unsigned candidate = preferred ^ attempt;
        struct note_version *v = &versions[candidate];
        if (v->valid && note_load_bank(note_lba(slot, candidate), v)) {
            *bank = candidate;
            *generation = v->generation;
            *length = v->length;
            return true;
        }
    }
    if (versions[0].valid || versions[1].valid)
        return false;
    *bank = 1;
    *generation = *length = note_data[0] = 0;
    return true;
}

static bool note_save(unsigned slot, unsigned old_bank, uint32_t generation, unsigned length)
{
    uint32_t lba = note_lba(slot, old_bank ^ 1);
    unsigned used = (length + SECTOR_SIZE - 1) / SECTOR_SIZE;
    uint16_t crc = 0;
    for (unsigned i = 0; i < length; ++i)
        crc = crc16_byte(crc, note_data[i]);
    for (unsigned block = 0; block < used; ++block) {
        unsigned base = block * SECTOR_SIZE;
        for (unsigned i = 0; i < SECTOR_SIZE; ++i)
            note_block[i] = base + i < length ? note_data[base + i] : 0;
        if (!sd_write_block(lba + 1 + block, note_block))
            return false;
    }
    memset(note_block, 0, sizeof note_block);
    le_store(note_block, 0x4e4c4c31, 4);
    le_store(note_block + 4, generation + 1, 4);
    le_store(note_block + 8, length, 2);
    le_store(note_block + 10, crc, 2);
    le_store(note_block + 12, ~length, 2);
    crc = 0;
    for (unsigned i = 0; i < 14; ++i)
        crc = crc16_byte(crc, note_block[i]);
    le_store(note_block + 14, crc, 2);
    return sd_write_block(lba, note_block);
}

enum { NOTE_LINE_COLUMNS = 100, NOTE_VISIBLE_LINES = 26 };

static unsigned note_line_end(unsigned start, unsigned length)
{
    unsigned end = start;
    while (end < length && end - start < NOTE_LINE_COLUMNS && note_data[end] != '\n')
        ++end;
    return end;
}

static unsigned note_next_line(unsigned start, unsigned length)
{
    unsigned end = note_line_end(start, length);
    return end < length && note_data[end] == '\n' ? end + 1 : end;
}

static bool note_new_slot(unsigned current, unsigned *empty)
{
    for (unsigned slot = 0; slot < NOTE_COUNT; ++slot) {
        struct note_version first, second;
        if (slot != current && note_version(slot, 0, &first) &&
            note_version(slot, 1, &second) && !first.valid && !second.valid) {
            *empty = slot;
            return true;
        }
    }
    return false;
}

static void note_editor(unsigned slot)
{
    unsigned bank, length;
    uint32_t generation;
    if (!note_open(slot, &bank, &generation, &length)) {
        say("\nCould not read note.\n");
        back();
        return;
    }
    bool dirty = false;
    unsigned caret = length, visible_top = 0;
    const char *notice = "";
    for (;;) {
        unsigned line_at = 0, last_line = 0;
        while (line_at < length) {
            unsigned next = note_next_line(line_at, length);
            if (next > caret || (next == length && note_data[length - 1] != '\n'))
                break;
            last_line = line_at;
            line_at = next;
        }
        unsigned line_end = note_line_end(line_at, length);
        if (line_at < visible_top)
            visible_top = line_at;
        unsigned bottom = visible_top;
        for (unsigned i = 1; i < NOTE_VISIBLE_LINES && bottom < length; ++i)
            bottom = note_next_line(bottom, length);
        while (bottom < line_at && visible_top < length) {
            visible_top = note_next_line(visible_top, length);
            bottom = note_next_line(bottom, length);
        }

        screen("NOTEPAD");
        say("  ");
        put(14);
        say(" Ctrl+N  NEW NOTE     Ctrl+S  SAVE ");
        put(16);
        say("   Note ");
        number(slot + 1);
        say(dirty ? " | unsaved" : " | saved on microSD");
        say("\n\n");
        unsigned start = visible_top;
        for (unsigned row = 0; row < NOTE_VISIBLE_LINES; ++row) {
            unsigned end = note_line_end(start, length);
            say("  ");
            for (unsigned pos = start; pos < end; ++pos) {
                if (pos == caret) put(15);
                put(note_data[pos]);
                if (pos == caret) put(16);
            }
            if (start == line_at && caret == end) {
                put(15);
                put(' ');
                put(16);
            }
            put('\n');
            if (end == length)
                break;
            start = note_next_line(start, length);
        }
        say("\n  Arrows move | Home/End line | Enter newline | Esc back\n");
        if (notice[0]) {
            say("  ");
            say(notice);
            put('\n');
        }
        notice = "";
        uint8_t k = key();
        if (k == 27 || k == 14) {
            if (dirty) {
                say("Discard unsaved changes? Y/N ");
                if (lower(key()) != 'y')
                    continue;
            }
            if (k == 27)
                return;
            unsigned fresh;
            if (!note_new_slot(slot, &fresh)) {
                notice = "No unused note slots.";
            } else {
                slot = fresh;
                length = caret = visible_top = generation = 0;
                bank = 1;
                dirty = false;
            }
        } else if (k == 19) {
            if (note_save(slot, bank, generation, length)) {
                ++generation;
                bank ^= 1;
                dirty = false;
                notice = "Saved to microSD.";
            } else {
                notice = "Save failed. Draft remains available.";
            }
        } else if (k == LEFT && caret) {
            --caret;
        } else if (k == RIGHT && caret < length) {
            ++caret;
        } else if (k == LINE_HOME) {
            caret = line_at;
        } else if (k == LINE_END) {
            caret = line_end;
        } else if (k == UP || k == DOWN) {
            unsigned target = k == UP ? last_line : note_next_line(line_at, length);
            if (target != line_at) {
                unsigned end = note_line_end(target, length);
                unsigned column = caret - line_at;
                caret = end - target < column ? end : target + column;
            }
        } else if ((k == 8 && caret) || (k == 127 && caret < length)) {
            if (k == 8)
                --caret;
            for (unsigned pos = caret; pos + 1 < length; ++pos)
                note_data[pos] = note_data[pos + 1];
            --length;
            dirty = true;
        } else if (k == 13 || k == '\n' || (k >= 32 && k <= 126)) {
            if (length + 1 >= sizeof note_data) {
                notice = "The note has reached its storage limit.";
            } else {
                for (unsigned pos = length; pos > caret; --pos)
                    note_data[pos] = note_data[pos - 1];
                note_data[caret++] = k == 13 ? '\n' : k;
                ++length;
                dirty = true;
            }
        }
    }
}

static void card_notes(void)
{
    for (;;) {
        screen("NOTEPAD");
        for (unsigned slot = 0; slot < NOTE_COUNT; ++slot) {
            unsigned bank, length;
            uint32_t generation;
            number(slot + 1);
            say("  ");
            if (!note_open(slot, &bank, &generation, &length)) {
                say("[Unreadable]");
            } else if (length) {
                for (unsigned i = 0; i < length && i < 60 && note_data[i] != '\n'; ++i)
                    put(note_data[i]);
            } else {
                say("[New note]");
            }
            put('\n');
        }
        say("\n1-8 open a note | Ctrl+N new | Esc back\n");
        uint8_t k = key();
        if (k == 27)
            return;
        if (k == 14) {
            unsigned fresh;
            if (note_new_slot(NOTE_COUNT, &fresh))
                note_editor(fresh);
        } else if (k >= '1' && k <= '8') {
            note_editor(k - '1');
        }
    }
}
