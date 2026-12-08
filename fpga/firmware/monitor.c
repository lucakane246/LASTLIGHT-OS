#include <stdint.h>
#include <stdbool.h>
#include "interface.h"

#include "platform.h"

enum { SECTOR_SIZE = 512, MENU_ENTRIES = 9, PAGE_LINES = 20, TEXT_COLUMNS = 76 };
static uint8_t sector[SECTOR_SIZE];
static uint8_t fat_sector[SECTOR_SIZE];
static bool cached, fat_cached, mounted;
static uint32_t cached_lba, cached_fat_lba;

static void put(uint8_t c)
{
    while (UART_BUSY) {}
    UART_TX = c;
}

static void say(const char *s)
{
    while (*s)
        put(*s++);
}

enum { UP = 0x80, DOWN, LEFT, RIGHT, F2, LINE_HOME, LINE_END, PAGE_UP, PAGE_DOWN, DIRECTORY_HOME };
static uint32_t home_context[14];
__attribute__((returns_twice)) int save_home_context(uint32_t *context);
__attribute__((noreturn)) void return_home(uint32_t *context);

static uint8_t key(void)
{
    for (;;) {
        uint8_t value;
        if (UART_RX_READY)
            value = UART_RX;
        else if (KEY_READY)
            value = KEY_RX;
        else
            continue;
        if (value == DIRECTORY_HOME)
            return_home(home_context);
        return value;
    }
}

static const char screen_rule[] = "\n  ------------------------------------------------------------\n\n";

static void screen_start(void)
{
    put(12);
    // Give the video writer time to start clearing its text viewport.
    // The board's output status also applies backpressure during the sweep.
    for (unsigned wait = 0; wait < BOARD_SCREEN_SETTLE; ++wait)
        __asm__ volatile ("nop");
    say("  LASTLIGHT OS / ");
}

static void screen(const char *title)
{
    screen_start();
    say(title);
    say(screen_rule);
}

static bool edit_line(char *draft, unsigned capacity)
{
    unsigned length = 0;
    for (;;) {
        uint8_t c = key();
        if (c == 27) {
            say("\n[Cancelled]\n");
            return false;
        }
        if (c == '\r' || c == '\n') {
            draft[length] = 0;
            put('\n');
            return true;
        }
        if (c == 8 || c == 127) {
            if (length) {
                --length;
                put(8);
                put(' ');
                put(8);
            }
        } else if (c >= 32 && c <= 126 && length + 1 < capacity) {
            draft[length++] = c;
            put(c);
        }
    }
}

static uint8_t lower(uint8_t c)
{
    return c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c;
}

static inline uint8_t spi_finish(void)
{
    while (SD_STATUS & 1) {}
    return SD_RX;
}

static uint8_t spi(uint8_t value)
{
    SD_TX = value;
    return spi_finish();
}

static void deselect(void)
{
    SD_CS = 1;
    spi(0xff);
}

static uint8_t crc7_byte(uint8_t crc, uint8_t value)
{
    for (unsigned bit = 0; bit < 8; ++bit) {
        bool feedback = (crc ^ value) & 0x80;
        crc <<= 1;
        if (feedback)
            crc ^= 0x12;
        value <<= 1;
    }
    return crc;
}

// Leaves CS low for the rest of the response or data block.
static uint8_t command(uint8_t number, uint32_t arg)
{
    deselect();
    SD_CS = 0;
    spi(0xff);
    uint8_t head = 0x40 | number;
    spi(head);
    uint8_t crc = crc7_byte(0, head);
    for (int shift = 24; shift >= 0; shift -= 8) {
        uint8_t value = arg >> shift;
        spi(value);
        crc = crc7_byte(crc, value);
    }
    spi(crc | 1);
    for (unsigned retry = 0; retry < 16; ++retry) {
        uint8_t response = spi(0xff);
        if ((response & 0x80) == 0)
            return response;
    }
    return 0xff;
}

static bool sd_init(void)
{
    cached = false;
    fat_cached = false;
    SD_DIV = BOARD_SD_INIT_DIV;
    SD_CS = 1;
    for (unsigned i = 0; i < 10; ++i)
        spi(0xff);

    unsigned tries = 16;
    while (command(0, 0) != 1)
        if (--tries == 0)
            goto fail;

    if (command(8, 0x1aa) != 1)
        goto fail;
    spi(0xff);
    spi(0xff);
    uint8_t voltage = spi(0xff);
    uint8_t pattern = spi(0xff);
    if ((voltage & 0xf) != 1 || pattern != 0xaa)
        goto fail;

    // Enable card-side command CRC checks. Always check data CRC on the host.
    if (command(59, 1) != 1)
        goto fail;
    // Even with immediate R1 replies, 2400 pairs at 337.5 kHz allow >1 s.
    enum { INIT_POLLS = 2400 };
    for (tries = 0; tries < INIT_POLLS; ++tries) {
        // Initialization can finish between two polls. CMD55 may report ready.
        if (command(55, 0) > 1)
            goto fail;
        uint8_t r1 = command(41, 0x40000000);
        if (r1 == 0)
            break;
        if (r1 != 1)
            goto fail;
    }
    if (tries == INIT_POLLS || command(58, 0) != 0)
        goto fail;
    uint8_t ocr_hi = spi(0xff);
    uint8_t ocr_mid = spi(0xff);
    spi(0xff);
    spi(0xff);
    if ((ocr_hi & 0xc0) != 0xc0 || (ocr_mid & 0x30) == 0)
        goto fail;
    deselect();
    SD_DIV = BOARD_SD_RUN_DIV;
    return true;

fail:
    deselect();
    return false;
}

static uint16_t crc16_byte(uint16_t crc, uint8_t value)
{
    // Fold one byte of the SD CRC-16 polynomial (0x1021) at a time.
    uint16_t feedback = (crc >> 8) ^ value;
    feedback ^= feedback >> 4;
    return (crc << 8) ^ (feedback << 12) ^ (feedback << 5) ^ feedback;
}

static bool read_block(uint32_t lba, uint8_t *destination)
{
    // Retry a completed block with a bad CRC once. A card in idle state
    // (or one returning no response) must negotiate again before reading.
    for (unsigned attempt = 0; attempt < 2; ++attempt) {
        uint8_t response = command(17, lba);
        if (response & 1)
            mounted = false;
        if (response != 0)
            goto fail;

        uint8_t token = 0xff;
        for (unsigned i = 0; i < 50000 && token == 0xff; ++i)
            token = spi(0xff);
        if (token == 0xff)
            mounted = false;
        if (token != 0xfe)
            goto fail;

        uint16_t crc = 0;
        SD_TX = 0xff;
        for (unsigned i = 0; i < SECTOR_SIZE; ++i) {
            uint8_t value = spi_finish();
            // Clock the next byte while storing and checking this one.
            SD_TX = 0xff;
            destination[i] = value;
            crc = crc16_byte(crc, value);
        }
        // The last iteration started the high CRC byte.
        uint16_t expected = (uint16_t)spi_finish() << 8;
        expected |= spi(0xff);
        deselect();
        if (crc == expected)
            return true;
    }
    return false;

fail:
    deselect();
    return false;
}

static bool read_sector(uint32_t lba)
{
    if (!cached || lba != cached_lba) {
        cached = read_block(lba, sector);
        cached_lba = lba;
    }
    return cached;
}

static uint16_t le16(const uint8_t *p)
{
    return (uint16_t)p[0] | (uint16_t)p[1] << 8;
}

static uint32_t le32(const uint8_t *p)
{
    return (uint32_t)le16(p) | (uint32_t)le16(p + 2) << 16;
}

static struct {
    uint32_t fat, data, cluster_count, root;
    uint8_t cluster_shift, cluster_sectors;
} volume;

static bool valid_cluster(uint32_t cluster)
{
    return cluster >= 2 && cluster - 2 < volume.cluster_count;
}

static bool signed_sector(void)
{
    return sector[510] == 0x55 && sector[511] == 0xaa;
}

static bool parse_bpb(uint32_t start, uint32_t limit)
{
    if (!signed_sector() || (sector[0] != 0xeb && sector[0] != 0xe9) ||
        le16(sector + 11) != SECTOR_SIZE || le16(sector + 17) != 0 ||
        le16(sector + 19) != 0 || le16(sector + 22) != 0 ||
        le16(sector + 42) != 0)
        return false;

    uint32_t reserved = le16(sector + 14);
    uint32_t fat_size = le32(sector + 36);
    uint32_t total = le32(sector + 32);
    unsigned copies = sector[16];
    unsigned spc = sector[13];
    uint16_t flags = le16(sector + 40);
    unsigned active = flags & 0x80 ? flags & 0xf : 0;
    if (!reserved || !fat_size || copies < 1 || copies > 2 || active >= copies ||
        spc == 0 || (spc & (spc - 1)) || total > limit || total > UINT32_MAX - start ||
        total <= reserved || fat_size > ((total - reserved) >> (copies - 1)))
        return false;

    uint32_t overhead = reserved + (fat_size << (copies - 1));
    unsigned shift = 0;
    while ((1u << shift) != spc)
        ++shift;
    uint32_t clusters = (total - overhead) >> shift;
    if (clusters < 65525 || clusters > 0x0fffffee || ((clusters + 129) >> 7) > fat_size)
        return false;

    volume.fat = start + reserved + (active ? fat_size : 0);
    volume.data = start + overhead;
    volume.cluster_count = clusters;
    volume.root = le32(sector + 44);
    volume.cluster_shift = shift;
    volume.cluster_sectors = spc;
    return valid_cluster(volume.root);
}

static uint32_t archive_base, archive_limit, detail_base, detail_limit;

static bool mount(void)
{
    archive_base = archive_limit = detail_base = detail_limit = 0;
    if (!read_sector(0) || !signed_sector())
        return false;
    if (parse_bpb(0, UINT32_MAX))
        return true;

    // Probing a partition overwrites the sector buffer, so keep the MBR entries.
    uint8_t entries[4 * 16];
    for (unsigned i = 0; i < sizeof entries; ++i)
        entries[i] = sector[446 + i];
    for (unsigned i = 0; i < sizeof entries; i += 16) {
        const uint8_t *entry = entries + i;
        uint32_t start = le32(entry + 8), length = le32(entry + 12);
        if (!start || !length || length > UINT32_MAX - start)
            continue;
        if (entry[4] == 0xda && length > 81) {
            archive_base = start;
            archive_limit = start + length;
        } else if (entry[4] == 0xdb) {
            detail_base = start;
            detail_limit = start + length;
        }
    }
    for (unsigned i = 0; i < sizeof entries; i += 16) {
        const uint8_t *entry = entries + i;
        if (entry[4] != 0x0b && entry[4] != 0x0c)
            continue;
        uint32_t start = le32(entry + 8);
        uint32_t length = le32(entry + 12);
        if (start && length && length <= UINT32_MAX - start &&
            read_sector(start) && parse_bpb(start, length))
            return true;
    }
    return false;
}

// One forward cursor for either the directory or a file. Checkpoint the
// chain at exponentially increasing intervals to catch cyclic FAT links.
struct stream {
    uint32_t cluster, checkpoint, span, steps;
    uint16_t offset;
    uint8_t block;
};

// Freestanding compiler support for copying FAT cursor checkpoints.
__attribute__((used, externally_visible)) void *memcpy(void *dest, const void *source, __SIZE_TYPE__ size)
{
    uint8_t *out = dest;
    const uint8_t *in = source;
    while (size--)
        *out++ = *in++;
    return dest;
}

__attribute__((used, externally_visible)) void *memset(void *dest, int value, __SIZE_TYPE__ size)
{
    uint8_t *out = dest;
    while (size--)
        *out++ = value;
    return dest;
}

static void begin_stream(struct stream *s, uint32_t cluster)
{
    s->cluster = cluster;
    s->checkpoint = cluster;
    s->span = 1;
    s->steps = 0;
    s->offset = 0;
    s->block = 0;
}

// 1 = data available, 0 = end of chain, -1 = invalid metadata or SD I/O.
static int stream_sector(struct stream *s)
{
    if (!valid_cluster(s->cluster))
        return -1;
    if (s->offset == SECTOR_SIZE) {
        if (++s->block == volume.cluster_sectors) {
            uint32_t fat_lba = volume.fat + (s->cluster >> 7);
            if (!fat_cached || fat_lba != cached_fat_lba) {
                fat_cached = read_block(fat_lba, fat_sector);
                cached_fat_lba = fat_lba;
            }
            if (!fat_cached)
                return -1;
            uint32_t next = le32(fat_sector + ((s->cluster & 127u) << 2)) & 0x0fffffff;
            if (next >= 0x0ffffff8)
                return 0;
            if (!valid_cluster(next) || next == s->checkpoint)
                return -1;
            if (++s->steps == s->span) {
                s->checkpoint = next;
                s->span <<= 1;
                s->steps = 0;
            }
            s->cluster = next;
            s->block = 0;
        }
        s->offset = 0;
    }
    uint32_t lba = volume.data + ((s->cluster - 2) << volume.cluster_shift) + s->block;
    return read_sector(lba) ? 1 : -1;
}

enum { LONG_NAME_SIZE = 61 };

struct file {
    uint32_t cluster, size;
    char stem[9], extension[4], long_name[LONG_NAME_SIZE];
    bool directory;
};
static struct file menu[MENU_ENTRIES];

struct document_cursor {
    struct stream stream;
    uint32_t remaining;
    bool skip_lf;
};

// Return with the first visible byte of the next page still pending.
static int document_page(struct document_cursor *cursor, bool display)
{
    unsigned lines = 0, column = 0;
    while (cursor->remaining) {
        struct stream *s = &cursor->stream;
        if (stream_sector(s) != 1)
            return -1;
        uint8_t c = sector[s->offset];
        if (cursor->skip_lf && c == '\n') {
            cursor->skip_lf = false;
            ++s->offset;
            --cursor->remaining;
            continue;
        }
        bool newline = c == '\n' || c == '\r';
        // Delay a soft wrap so an explicit line ending uses the same break.
        if (!newline && column == TEXT_COLUMNS) {
            if (display)
                put('\n');
            column = 0;
            ++lines;
        }
        if (lines == PAGE_LINES)
            return 1;

        ++s->offset;
        --cursor->remaining;
        cursor->skip_lf = c == '\r';
        if (newline) {
            if (display)
                put('\n');
            column = 0;
            ++lines;
        } else {
            if (display)
                put(c == '\t' ? ' ' : (c >= 32 && c <= 126 ? c : '.'));
            ++column;
        }
    }
    return 0;
}

static void back(void);
static bool integer(const char **text, int *out, int limit)
{
    const char *p = *text;
    while (*p == ' ')
        ++p;
    bool negative = *p == '-';
    if (negative || *p == '+')
        ++p;
    if (*p < '0' || *p > '9')
        return false;
    int n = 0;
    do {
        n = 10 * n + (*p++ - '0');
        if (n > limit)
            return false;
    } while (*p >= '0' && *p <= '9');
    *text = p;
    *out = negative ? -n : n;
    return true;
}

static void number(int n)
{
    char digits[10];
    unsigned length = 0;
    if (n < 0) {
        put('-');
        n = -n;
    }
    do {
        digits[length++] = '0' + (n % 10);
        n /= 10;
    } while (n);
    while (length)
        put(digits[--length]);
}
static const char remount_hint[] = "Reopen Library or run mount in Console.\n";

static void file_read_failed(void)
{
    say("\n[File read failed]\n");
    if (!mounted)
        say(remount_hint);
    back();
}

static void page_keys(bool previous, bool next, bool reading)
{
    if (next) {
        if (reading)
            say("Space/");
        say("N/Right next | ");
    }
    if (previous)
        say("P/Left prev | R first | ");
}

static void file_page(struct file file)
{
    enum { HISTORY = 8 };
    struct document_cursor first, cursor, history[HISTORY];
    begin_stream(&first.stream, file.cluster);
    first.remaining = file.size;
    first.skip_lf = false;
    unsigned page = 0, oldest = 0;
    history[0] = first;

    for (;;) {
        screen_start();
        if (*file.long_name) {
            say(file.long_name);
            say("    Page ");
        } else {
            say(file.stem);
            say(".TXT    Page ");
        }
        number(page + 1);
        say(screen_rule);
        if (!file.size) {
            say("[Empty file]\n");
            back();
            return;
        }
        cursor = history[page % HISTORY];
        int more = document_page(&cursor, true);
        if (more < 0) {
            file_read_failed();
            return;
        }
        if (!more)
            say("\n[End of file]\n");
        page_keys(page != 0, more > 0, true);
        say(more ? "Esc results\n" : "Esc/Enter results\n");
        for (;;) {
            uint8_t choice = lower(key());
            bool enter = choice == '\r' || choice == '\n';
            if (choice == DOWN)
                choice = 'n';
            if (choice == UP)
                choice = 'p';
            if (choice == 'q' || choice == 27 || (!more && enter))
                return;
            if (more && (choice == ' ' || choice == 'n' || choice == RIGHT || enter)) {
                ++page;
                history[page % HISTORY] = cursor;
                if (page - oldest == HISTORY)
                    ++oldest;
                break;
            }
            if (page && choice == 'r') {
                page = oldest = 0;
                history[0] = first;
                break;
            }
            if (page && (choice == 'p' || choice == LEFT)) {
                --page;
                if (page < oldest) {
                    // Rebuild older checkpoints by streaming from the start.
                    // The common backwards path reuses cached cursor state.
                    cursor = first;
                    for (unsigned i = 0; i < page; ++i) {
                        history[i % HISTORY] = cursor;
                        if (document_page(&cursor, false) != 1) {
                            file_read_failed();
                            return;
                        }
                    }
                    history[page % HISTORY] = cursor;
                    oldest = page >= HISTORY ? page - HISTORY + 1 : 0;
                }
                break;
            }
        }
    }
}

static char query[17];
static uint8_t query_length;
static bool query_exact;

static void set_query(const char *draft)
{
    while (*draft == ' ')
        ++draft;
    unsigned length = 0;
    while ((query[length] = draft[length]))
        ++length;
    while (length && query[length - 1] == ' ')
        query[--length] = 0;
    bool suffix = length >= 4 && query[length - 4] == '.' &&
        lower(query[length - 3]) == 't' && lower(query[length - 2]) == 'x' &&
        lower(query[length - 1]) == 't';
    query_length = suffix ? length - 4 : length;
    query_exact = suffix;
}

static bool matches(const uint8_t *name)
{
    if (!query_length)
        return true;
    unsigned length = 0;
    while (length < 8 && name[length] != ' ')
        ++length;
    if (query_exact && length != query_length)
        return false;
    for (unsigned i = 0; i + query_length <= length; ++i) {
        unsigned j = 0;
        while (j < query_length &&
               lower(name[i + j]) == lower(query[j]))
            ++j;
        if (j == query_length)
            return true;
    }
    return false;
}

static char pending_name[LONG_NAME_SIZE];

static uint8_t short_name_checksum(const uint8_t *entry)
{
    uint8_t sum = 0;
    for (unsigned i = 0; i < 11; ++i)
        sum = ((sum >> 1) | (sum << 7)) + entry[i];
    return sum;
}

// FAT32 stores long names in reverse-order slots preceding the short entry.
// Read across cluster boundaries and use the name only after validating its
// ordinal sequence and short-name checksum.
static bool long_name_slot(const uint8_t *entry, unsigned *remaining, uint8_t *checksum)
{
    static const uint8_t offsets[] = {1,3,5,7,9,14,16,18,20,22,24,28,30};
    unsigned part = entry[0] & 31;
    if (entry[0] & 0x40) {
        memset(pending_name, 0, sizeof pending_name);
        *remaining = part;
        *checksum = entry[13];
    }
    if (!part || part > 20 || part != *remaining || entry[13] != *checksum ||
        entry[12] || le16(entry + 26))
        return false;
    unsigned start = (part - 1) * 13;
    for (unsigned i = 0; i < 13 && start + i < LONG_NAME_SIZE - 1; ++i) {
        unsigned character = le16(entry + offsets[i]);
        if (!character || character == 0xffff)
            break;
        pending_name[start + i] = character >= 32 && character <= 126 ? character : '?';
    }
    --*remaining;
    return true;
}

static int next_entry(struct stream *dir, bool files)
{
    bool named = false;
    uint8_t checksum = 0;
    unsigned remaining = 0;
    pending_name[0] = 0;
    for (;;) {
        int more = stream_sector(dir);
        if (more <= 0)
            return more;
        const uint8_t *entry = sector + dir->offset;
        if (entry[0] == 0)
            return 0;
        if (files && entry[0] != 0xe5 && entry[11] == 0x0f) {
            named = long_name_slot(entry, &remaining, &checksum);
            if (!named)
                remaining = 0;
        } else {
            bool text = !(entry[11] & 0x10) && le16(entry + 8) == 0x5854 && entry[10] == 'T';
            if (entry[0] != 0xe5 && entry[0] != '.' && !(entry[11] & 8) &&
                (files || (text && matches(entry)))) {
                if (!named || remaining || short_name_checksum(entry) != checksum)
                    pending_name[0] = 0;
                return 1;
            }
            named = false;
            remaining = 0;
        }
        dir->offset += 32;
    }
}

static int list_page(struct stream *dir, unsigned *count, bool store, bool files)
{
    *count = 0;
    while (*count < MENU_ENTRIES) {
        int more = next_entry(dir, files);
        if (more <= 0)
            return more;
        const uint8_t *entry = sector + dir->offset;
        dir->offset += 32;
        if (store) {
            struct file *file = &menu[*count];
            file->cluster = (((uint32_t)le16(entry + 20) << 16) |
                             le16(entry + 26)) & 0x0fffffff;
            file->size = le32(entry + 28);
            file->directory = (entry[11] & 0x10) != 0;
            unsigned extension = 0;
            while (extension < 3 && entry[8 + extension] != ' ') {
                uint8_t c = entry[8 + extension];
                file->extension[extension++] = c >= 32 && c <= 126 ? c : '?';
            }
            file->extension[extension] = 0;
            unsigned length = 0;
            while (length < 8 && entry[length] != ' ') {
                uint8_t c = entry[length];
                file->stem[length++] = c >= 32 && c <= 126 ? c : '?';
            }
            file->stem[length] = 0;
            memcpy(file->long_name, pending_name, sizeof file->long_name);
        }
        ++*count;
    }
    // Leave the stream before the next name chain so the next page can
    // recover its long name as well as its alias.
    struct stream lookahead = *dir;
    return next_entry(&lookahead, files);
}

static bool archive_notes_available(void);
static void card_notes(void);

static void directory_screen(unsigned count, unsigned selected, bool previous, int more, bool files, unsigned depth)
{
    screen(files ? "FILES / FAT32" : "OFFLINE LIBRARY");
    if (!files && query[0]) {
        say("  Filter: ");
        say(query);
        say("\n\n");
    }
    if (!count && more >= 0)
        say(files ? "[Empty directory]\n" : "[No matching TXT files]\n");
    for (unsigned i = 0; i < count; ++i) {
        put(i == selected ? '>' : ' ');
        put('1' + i);
        say("  ");
        if (*menu[i].long_name)
            say(menu[i].long_name);
        else
            say(menu[i].stem);
        if (menu[i].directory)
            say("/");
        else if (!*menu[i].long_name && menu[i].extension[0]) {
            put('.');
            say(menu[i].extension);
        }
        put('\n');
    }
    if (more < 0)
        return;
    if (count)
        say("Up/Down select | Enter/1-9 read\n");
    page_keys(previous, more > 0, false);
    if (files && !depth && archive_notes_available())
        say("O open Notes folder | ");
    say(files ? (depth ? "R refresh | Esc parent\n" : "R refresh | Esc exit\n") : "/ search | Esc exit\n");
}

static void directory(bool files)
{
    if (!mounted) {
        say("\nPress i to mount a FAT32 card. Esc back.\n");
        return;
    }
    enum { DIRECTORY_HISTORY = 8 };
    struct stream first, dir, history[DIRECTORY_HISTORY];
    uint32_t parents[12];
    unsigned page = 0, oldest = 0, selected = 0, count, depth = 0;
    set_query("");
    begin_stream(&first, volume.root);
    history[0] = first;
    for (;;) {
        dir = history[page % DIRECTORY_HISTORY];
        int more = list_page(&dir, &count, true, files);
        if (selected >= count)
            selected = 0;
        directory_screen(count, selected, page != 0, more, files, depth);
        if (more < 0)
            goto directory_failed;
        for (;;) {
            uint8_t choice = lower(key());
            if (choice == 'q' || choice == 27) {
                if (!depth)
                    return;
                begin_stream(&first, parents[--depth]);
                page = oldest = selected = 0;
                history[0] = first;
                break;
            }
            if (choice == 'j')
                choice = DOWN;
            if (choice == 'k')
                choice = UP;
            if (count && (choice == UP || choice == DOWN)) {
                selected = (selected + (choice == UP ? count - 1 : 1)) % count;
            } else if (choice == 'o' && files && !depth && archive_notes_available()) {
                card_notes();
                if (!mounted)
                    return;
            } else if (choice == 'r' || (!files && (choice == '/' || choice == '?'))) {
                if (choice == '/') {
                    char draft[sizeof query];
                    say("\nFilename contains (blank for all)\n> ");
                    if (!edit_line(draft, sizeof draft)) {
                        directory_screen(count, selected, page != 0, more, files, depth);
                        continue;
                    }
                    set_query(draft);
                } else if (choice == '?') {
                    set_query("FIELDREF.TXT");
                } else {
                    cached = fat_cached = false;
                }
                page = oldest = selected = 0;
                history[0] = first;
                break;
            } else if (more && (choice == 'n' || choice == RIGHT)) {
                ++page;
                history[page % DIRECTORY_HISTORY] = dir;
                if (page - oldest == DIRECTORY_HISTORY)
                    ++oldest;
                selected = 0;
                break;
            } else if (page && (choice == 'p' || choice == LEFT)) {
                --page;
                if (page < oldest) {
                    // Rebuild older page starts from the directory stream.
                    dir = first;
                    for (unsigned i = 0; i < page; ++i) {
                        history[i % DIRECTORY_HISTORY] = dir;
                        if (list_page(&dir, &count, false, files) != 1)
                            goto directory_failed;
                    }
                    history[page % DIRECTORY_HISTORY] = dir;
                    oldest = page >= DIRECTORY_HISTORY ? page - DIRECTORY_HISTORY + 1 : 0;
                }
                selected = 0;
                break;
            } else if (count && (choice == '\r' || choice == '\n' ||
                                 (choice >= '1' && (unsigned)(choice - '1') < count))) {
                if (choice >= '1')
                    selected = choice - '1';
                struct file *file = &menu[selected];
                if (file->directory) {
                    if (depth == sizeof parents / sizeof *parents || !valid_cluster(file->cluster)) {
                        say("\n[Cannot open directory]\n");
                        continue;
                    }
                    parents[depth++] = first.cluster;
                    begin_stream(&first, file->cluster);
                    page = oldest = selected = 0;
                    history[0] = first;
                    break;
                }
                if (file->extension[0] == 'T' && file->extension[1] == 'X' && file->extension[2] == 'T') {
                    file_page(*file);
                } else {
                    say("\n");
                    number((int)(file->size >> 10));
                    say(" KiB | TXT viewer available for text files\n");
                    back();
                }
            } else {
                continue;
            }
            if (!mounted)
                return;
            directory_screen(count, selected, page != 0, more, files, depth);
        }
    }
directory_failed:
    mounted = false;
    say("\n[Directory read failed]\n");
    say(remount_hint);
    back();
}

// One screen-width entry. Commit only on Enter so Esc preserves the old note.
static char note[65];

static void field_note(void)
{
    char draft[sizeof note];
    say("FIELD NOTE / RAM ONLY\n");
    say(note[0] ? note : "[No note]");
    say("\ne replace | q back\n");
    for (;;) {
        uint8_t choice = lower(key());
        if (choice == 'q' || choice == 27)
            return;
        if (choice == 'e')
            break;
    }
    say("64 chars | Enter save | Esc cancel\n");
    if (edit_line(draft, sizeof draft)) {
        for (unsigned i = 0; (note[i] = draft[i]); ++i) {}
        say(note[0] ? "[Note saved in RAM]\n" : "[Note cleared]\n");
    }
}

#include "archive.inc"
#include "card_notes.inc"

static bool archive_notes_available(void)
{
    return mounted && card.ready;
}

static bool try_mount_card(void)
{
    card.ready = false;
    mounted = false;
    if (!sd_init())
        return false;
    mounted = mount();
    card.base = archive_base;
    card.limit = archive_limit;
    if (mounted && card.base)
        card_mount();
    return true;
}

static void mount_card(void)
{
    if (!try_mount_card()) {
        say("\nSD INIT FAILED OR UNSUPPORTED CARD\n");
    } else {
        say("\nSDHC READY\n");
        say(mounted ? "FAT32 library mounted\n" : "FAT32 mount failed\n");
    }
}

static void hardware_status(void)
{
#ifdef SOC_ID
    if (SOC_ID == 0x4c4c0001) {
        uint32_t board = SOC_BOARD, memory = SOC_MEMORY, video = SOC_VIDEO;
        uint32_t peripherals = SOC_STATUS;
        say(board == 1 ? "Board profile: GW2AR-LV18\n" :
            board == 2 ? "Board profile: FPGA simulation\n" : "Board profile: unidentified\n");
        say("CPU: RV32I | Configured clock: ");
        number(SOC_CLOCK);
        say(" Hz\nMemory: ");
        number(memory >> 16);
        say(" KiB ROM | ");
        number(memory & 0xffff);
        say(" KiB RAM\n");
        if (video) {
            say("Video output: ");
            number(video >> 16);
            say(" x ");
            number(video & 0xffff);
            say(peripherals & 1 ? " | Controller ready\n" : " | Controller unavailable\n");
            if (board != 2)
                say(peripherals & 2 ? "USB keyboard: Detected\n" : "USB keyboard: Undetected\n");
        }
        return;
    }
#endif
    say("CPU: RV32I | Hardware profile unavailable\n");
}

static void status(bool refresh_card)
{
    bool sd_ready = (!refresh_card && mounted) || try_mount_card();
    hardware_status();
    int root_texts = 0;
    if (mounted) {
        struct stream dir;
        begin_stream(&dir, volume.root);
        cached = fat_cached = false;
        set_query("");
        int result;
        while ((result = next_entry(&dir, false)) > 0) {
            ++root_texts;
            dir.offset += 32;
        }
        if (result < 0) {
            mounted = card.ready = false;
            sd_ready = false;
        }
    }
    if (mounted) {
        say("SD: FAT32 mounted | Root TXT files: ");
        number(root_texts);
        say("\nFAT32 data area MiB: ");
        number((int)(volume.cluster_count >> (11 - volume.cluster_shift)));
        put('\n');
        if (card.ready) {
            say("Reference library: ");
            number(card.documents - card.images);
            say(" texts | ");
            number(card.images);
            say(" images\n");
        }
    } else {
        say(sd_ready ? "SD: Responding | FAT32 volume unavailable\n" :
                       "SD: No readable SDHC card\n");
    }
    uint32_t dropped = UART_RX_DROPPED;
    say("UART RX dropped: ");
    number((int)dropped);
    say(dropped == 255 ? "+\n" : "\n");
}

static void system_page(void)
{
    for (;;) {
        screen("SYSTEM");
        status(true);
        say("\nR refresh | Esc / Enter back\n");
        uint8_t c;
        do {
            c = lower(key());
        } while (c != 'r' && c != 27 && c != '\r' && c != '\n');
        if (c != 'r')
            return;
    }
}

static void back(void)
{
    say("\nEsc / Enter back\n");
    uint8_t c;
    do {
        c = key();
    } while (c != 27 && c != '\r' && c != '\n');
}

#include "expressions.inc"

#include "shell.inc"

#include "sunrise.inc"

static void directory_tile_line(const char *text, uint8_t style)
{
    say("  ");
    put(style);
    say("  ");
    say(text);
    put(17);
    put(16);
    put('\n');
}

static void draw_home(unsigned selected)
{
    screen("DIRECTORY");
    put('\n');
    for (unsigned i = 0; i < sizeof modules / sizeof *modules; ++i) {
        uint8_t style = i == selected ? 15 : 14;
        directory_tile_line("", style);
        directory_tile_line(modules[i], style);
        directory_tile_line(board_descriptions[i], style);
        directory_tile_line("", style);
        directory_tile_line("", style);
        say("\n");
    }
    say("  Up/Down SELECT    Enter OPEN    F2 CONSOLE\n");
}

void monitor(void)
{
#ifdef SOC_ID
    sunrise();
#endif
    for (unsigned i = 0; i < BOARD_BOOT_DRAIN; ++i)
        discard_boot_input();
    save_home_context(home_context);
    unsigned selected = 0;
    unsigned count = sizeof modules / sizeof *modules;
    for (;;) {
        draw_home(selected);
        for (;;) {
            uint8_t c = lower(key());
            if (c == UP || c == DOWN || c == 'k' || c == 'j') {
                selected = (selected + (c == UP || c == 'k' ? count - 1 : 1)) % count;
                break;
            }
            if (c == F2) {
                shell();
                break;
            }
            if (c != '\r' && c != '\n')
                continue;
            if (selected != MODULE_SYSTEM)
                screen(modules[selected]);
            switch (selected) {
            case MODULE_LIBRARY: case MODULE_FILES:
                if (!mounted)
                    mount_card();
                if (mounted) {
                    if (selected == MODULE_LIBRARY && card.ready)
                        card_library();
                    else
                        directory(selected == MODULE_FILES);
                }
                else
                    back();
                break;
            case MODULE_NOTES:
                if (!mounted)
                    mount_card();
                if (mounted && card.ready)
                    card_notes();
                else
                    field_note();
                break;
            case MODULE_SYSTEM: system_page(); break;
            }
            break;
        }
    }
}
