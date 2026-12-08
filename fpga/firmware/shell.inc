// The command prompt shares the Files and Library drivers with the menu.
static char *word(char **line)
{
    while (**line == ' ')
        ++*line;
    char quote = **line == '"' || **line == '\'' ? *(*line)++ : 0;
    char *start = *line;
    while (**line && (quote ? **line != quote : **line != ' ')) {
        **line = lower(**line);
        ++*line;
    }
    if (**line)
        *(*line)++ = 0;
    return start;
}

static const struct unit {
    char name[6];
    uint8_t group;
    float factor;
} units[] = {
    {"mm",1,.001f}, {"cm",1,.01f}, {"m",1,1}, {"km",1,1000}, {"in",1,.0254f},
    {"ft",1,.3048f}, {"yd",1,.9144f}, {"mi",1,1609.344f},
    {"cm2",2,.0001f}, {"m2",2,1}, {"ha",2,10000}, {"km2",2,1000000}, {"ft2",2,.09290304f},
    {"mg",3,.000001f}, {"g",3,.001f}, {"kg",3,1}, {"oz",3,.028349523f}, {"lb",3,.45359237f},
    {"ml",4,.001f}, {"l",4,1}, {"fl-oz",4,.02957353f}, {"qt",4,.946352946f}, {"gal",4,3.785411784f},
    {"ms",5,.001f}, {"s",5,1}, {"min",5,60}, {"h",5,3600}, {"d",5,86400},
    {"m/s",6,1}, {"km/h",6,.277777778f}, {"mph",6,.44704f},
    {"pa",7,1}, {"kpa",7,1000}, {"bar",7,100000}, {"atm",7,101325}, {"psi",7,6894.757f},
    {"c",8,1}, {"f",8,1}, {"k",8,1}
};

static const struct unit *lookup_unit(const char *name)
{
    for (unsigned i = 0; i < sizeof units / sizeof *units; ++i)
        if (named(units[i].name, name))
            return &units[i];
    return 0;
}

static void conversion(char *line)
{
    char *number_text = word(&line);
    const struct unit *source = lookup_unit(word(&line));
    const struct unit *target = lookup_unit(word(&line));
    float value;
    if (!source || !target || source->group != target->group ||
        *word(&line) || !evaluate(number_text, 0, &value)) {
        say("Use matching units, for example: 72 km/h m/s\n");
        return;
    }
    if (source->group == 8) {
        if (*source->name == 'f')
            value = (value - 32) * (5.0f / 9.0f);
        if (*source->name == 'k')
            value -= 273.15f;
        if (*target->name == 'f')
            value = value * (9.0f / 5.0f) + 32;
        if (*target->name == 'k')
            value += 273.15f;
    } else {
        value *= source->factor / target->factor;
    }
    if (!(magnitude(value) <= 1000000000.0f)) {
        say("Result exceeds calculator range\n");
        return;
    }
    expression_number(value);
    put(' ');
    say(target->name);
    put('\n');
}

static void file_name(const struct file *file, char *name)
{
    unsigned length = 0;
    for (unsigned i = 0; file->stem[i]; ++i)
        name[length++] = file->stem[i];
    if (*file->extension) {
        name[length++] = '.';
        for (unsigned i = 0; file->extension[i]; ++i)
            name[length++] = file->extension[i];
    }
    name[length] = 0;
}

static bool same_filename(const char *stored, const char *target)
{
    while (*stored && lower(*stored) == *target) {
        ++stored;
        ++target;
    }
    return !*stored && !*target;
}

static bool shell_files(uint32_t directory, const char *target, struct file *found)
{
    struct stream stream;
    begin_stream(&stream, directory);
    unsigned visible = 0;
    for (;;) {
        unsigned count;
        int more = list_page(&stream, &count, true, true);
        if (more < 0)
            return false;
        for (unsigned i = 0; i < count; ++i) {
            char name[13];
            file_name(&menu[i], name);
            if (target) {
                if (same_filename(name, target) ||
                    (*menu[i].long_name && same_filename(menu[i].long_name, target))) {
                    *found = menu[i];
                    return true;
                }
            } else {
                say(*menu[i].long_name ? menu[i].long_name : name);
                if (menu[i].directory)
                    put('/');
                put('\n');
                if (++visible % 16 == 0) {
                    say("Enter more | Esc stop\n");
                    uint8_t k = key();
                    if (k == 27)
                        return true;
                }
            }
        }
        if (!more)
            return target == 0;
    }
}

static void shell(void)
{
    screen("CONSOLE");
    say("help lists commands. Esc returns to the Directory.\n");
    char draft[140], path[12][13];
    uint32_t parents[13];
    unsigned depth = 0;
    for (;;) {
        say("ll:/");
        if (depth)
            say(path[depth - 1]);
        say("> ");
        if (!edit_line(draft, sizeof draft))
            return;
        char *args = draft;
        const char *command = word(&args);
        if (named(command, "exit"))
            return;
        if (named(command, "help")) {
            say("ls | cd DIR | cd .. | pwd | cat FILE.TXT | clear\n"
                "library | notes | status | mount | calc EXPR | convert VALUE FROM TO\n");
        } else if (named(command, "clear")) {
            screen("CONSOLE");
        } else if (named(command, "calc")) {
            float result;
            if (evaluate(args, 0, &result)) {
                answer = result;
                expression_number(result);
                put('\n');
            } else {
                say("Invalid expression\n");
            }
        } else if (named(command, "convert")) {
            conversion(args);
        } else if (named(command, "status")) {
            status(false);
        } else if (named(command, "mount")) {
            mount_card();
            depth = 0;
        } else if (named(command, "library")) {
            if (!mounted)
                mount_card();
            if (mounted && card.ready)
                card_library();
            else if (mounted)
                directory(false);
            screen("CONSOLE");
        } else if (named(command, "notes")) {
            if (mounted && card.ready)
                card_notes();
            else
                field_note();
            screen("CONSOLE");
        } else if (named(command, "pwd")) {
            put('/');
            for (unsigned i = 0; i < depth; ++i) {
                say(path[i]);
                if (i + 1 < depth)
                    put('/');
            }
            put('\n');
        } else if (named(command, "ls") || named(command, "cd") || named(command, "cat")) {
            if (!mounted) {
                mount_card();
                depth = 0;
            }
            if (!mounted)
                continue;
            parents[0] = volume.root;
            struct file file;
            char *target = word(&args);
            if (named(command, "ls")) {
                if (!shell_files(parents[depth], 0, &file))
                    say("Directory read failed\n");
            } else if (named(command, "cd")) {
                if (!*target || named(target, "/")) {
                    depth = 0;
                } else if (named(target, "..")) {
                    if (depth)
                        --depth;
                } else if (depth < 12 && shell_files(parents[depth], target, &file) && file.directory) {
                    parents[depth + 1] = file.cluster;
                    file_name(&file, path[depth++]);
                } else {
                    say("Folder unavailable\n");
                }
            } else if (shell_files(parents[depth], target, &file) && !file.directory &&
                       named(file.extension, "TXT")) {
                file_page(file);
                screen("CONSOLE");
            } else {
                say("TXT file unavailable\n");
            }
        } else if (*command) {
            say("Unknown command. Type help.\n");
        }
    }
}
