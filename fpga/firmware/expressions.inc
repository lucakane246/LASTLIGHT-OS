// Small bounded expression evaluator for the freestanding RV32I build.
struct expression {
    const char *next;
    float x;
    unsigned depth;
    bool valid;
};

static float answer;
static bool degrees;
static const float pi = 3.14159265358979323846f;

static float magnitude(float x)
{
    return x < 0 ? -x : x;
}

static void space(struct expression *e)
{
    while (*e->next == ' ')
        ++e->next;
}

static bool letter(char c)
{
    return c >= 'a' && c <= 'z';
}

static bool digit(char c)
{
    return c >= '0' && c <= '9';
}

static bool named(const char *name, const char *word)
{
    while (*name && *name == *word) {
        ++name;
        ++word;
    }
    return !*name && !*word;
}

static float invalid(struct expression *e)
{
    e->valid = false;
    return 0;
}

static float root_value(float x)
{
    float r = x > 1 ? x : 1;
    for (unsigned i = 0; i < 24; ++i)
        r = 0.5f * (r + x / r);
    return x ? r : 0;
}

static float sine(float value)
{
    if (value > 10000000 || value < -10000000)
        return 0;
    int turns = (int)(value / (2 * pi));
    float x = value - turns * (2 * pi);
    if (x > pi)
        x -= 2 * pi;
    if (x < -pi)
        x += 2 * pi;
    float out = x, term = x, square = x * x;
    for (int n = 2; n <= 12; n += 2) {
        term *= -square / (n * (n + 1));
        out += term;
    }
    return out;
}

static float ln_value(float x)
{
    int exponent = 0;
    while (x >= 2) {
        x *= 0.5f;
        ++exponent;
    }
    while (x < 1) {
        x *= 2;
        --exponent;
    }
    float z = (x - 1) / (x + 1), out = z, term = z;
    for (int i = 3; i <= 17; i += 2) {
        term *= z * z;
        out += term / i;
    }
    return 2 * out + exponent * 0.69314718056f;
}

static float exponential(float x)
{
    if (x < -30)
        return 0;
    int power = (int)(x / 0.69314718056f);
    x -= power * 0.69314718056f;
    float out = 1, term = 1;
    for (int i = 1; i <= 10; ++i) {
        term *= x / i;
        out += term;
    }
    while (power > 0) {
        out *= 2;
        --power;
    }
    while (power < 0) {
        out *= 0.5f;
        ++power;
    }
    return out;
}

static float atan_value(float value)
{
    float x = magnitude(value);
    bool inverse = x > 1;
    if (inverse)
        x = 1 / x;
    bool shifted = x > 0.41421356f;
    if (shifted)
        x = (x - 1) / (x + 1);
    float out = x, term = x;
    for (int i = 3; i <= 17; i += 2) {
        term *= -x * x;
        out += term / i;
    }
    if (shifted)
        out += pi / 4;
    if (inverse)
        out = pi / 2 - out;
    return value < 0 ? -out : out;
}

static float power_value(struct expression *e, float x, float y)
{
    if (y < -1000 || y > 1000 || (!x && y <= 0))
        return invalid(e);
    int whole = (int)y;
    if (whole == y) {
        unsigned n = whole < 0 ? -whole : whole;
        float base = whole < 0 ? 1 / x : x, out = 1;
        while (n) {
            if (n & 1)
                out *= base;
            n >>= 1;
            if (n)
                base *= base;
        }
        return out;
    }
    if (x <= 0)
        return invalid(e);
    float exponent = y * ln_value(x);
    return exponent <= 22 ? exponential(exponent) : invalid(e);
}

static float factorial_value(struct expression *e, float x)
{
    if (x < 0 || x > 12 || (int)x != x)
        return invalid(e);
    float out = 1;
    for (int n = (int)x; n > 1; --n)
        out *= n;
    return out;
}

static float apply_function(struct expression *e, const char *name, float x)
{
    if (named(name, "sqrt"))
        return x < 0 ? invalid(e) : root_value(x);
    if (named(name, "abs"))
        return magnitude(x);
    if (named(name, "factorial"))
        return factorial_value(e, x);
    if (named(name, "exp"))
        return x <= 22 ? exponential(x) : invalid(e);
    if (named(name, "ln") || named(name, "log") || named(name, "log10"))
        return x <= 0 ? invalid(e) : ln_value(x) / (named(name, "ln") ? 1 : 2.302585093f);
    float result, angle = degrees ? x * (pi / 180) : x;
    if (named(name, "sin"))
        return sine(angle);
    if (named(name, "cos"))
        return sine(angle + pi / 2);
    if (named(name, "tan")) {
        float cosine = sine(angle + pi / 2);
        return magnitude(cosine) < 0.000001f ? invalid(e) : sine(angle) / cosine;
    }
    if (named(name, "atan")) {
        result = atan_value(x);
    } else if (named(name, "asin") || named(name, "acos")) {
        if (magnitude(x) > 1)
            return invalid(e);
        result = magnitude(x) == 1 ? x * pi / 2 : atan_value(x / root_value(1 - x * x));
        if (named(name, "acos"))
            result = pi / 2 - result;
    } else {
        return invalid(e);
    }
    return degrees ? result * (180 / pi) : result;
}

static float expr_sum(struct expression *e);
static float expr_unary(struct expression *e);

static float atom(struct expression *e)
{
    space(e);
    float value = 0;
    char name[12] = {0};
    if (letter(*e->next)) {
        unsigned length = 0;
        while (letter(*e->next) || digit(*e->next)) {
            if (length >= sizeof name - 1)
                return invalid(e);
            name[length++] = *e->next++;
        }
        if (named(name, "x")) return e->x;
        if (named(name, "ans")) return answer;
        if (named(name, "pi")) return pi;
        if (named(name, "e")) return 2.71828182846f;
        space(e);
        if (*e->next != '(')
            return invalid(e);
    }
    if (*e->next == '(') {
        ++e->next;
        value = expr_sum(e);
        space(e);
        if (*e->next != ')')
            return invalid(e);
        ++e->next;
        return name[0] ? apply_function(e, name, value) : value;
    }
    if (!digit(*e->next) && !(*e->next == '.' && digit(e->next[1])))
        return invalid(e);
    while (digit(*e->next))
        value = value * 10 + (*e->next++ - '0');
    if (*e->next == '.') {
        ++e->next;
        float scale = 1;
        while (digit(*e->next)) {
            scale *= 0.1f;
            value += scale * (*e->next++ - '0');
        }
    }
    if (*e->next == 'e' && (digit(e->next[1]) || e->next[1] == '+' || e->next[1] == '-')) {
        const char *position = e->next + 1;
        int exponent;
        if (!integer(&position, &exponent, 30))
            return invalid(e);
        e->next = position;
        while (exponent > 0) {
            value *= 10;
            --exponent;
        }
        while (exponent < 0) {
            value *= 0.1f;
            ++exponent;
        }
    }
    return value;
}

static float expr_unary(struct expression *e)
{
    if (++e->depth > 14)
        return invalid(e);
    space(e);
    float value;
    char sign = *e->next;
    if (sign == '-' || sign == '+') {
        ++e->next;
        value = expr_unary(e);
        if (sign == '-')
            value = -value;
    } else {
        value = atom(e);
        space(e);
        while (e->valid && *e->next == '!') {
            ++e->next;
            value = factorial_value(e, value);
            space(e);
        }
        if (e->valid && *e->next == '^') {
            ++e->next;
            float exponent = expr_unary(e);
            value = power_value(e, value, exponent);
        }
    }
    --e->depth;
    if (!(value >= -1000000000.0f && value <= 1000000000.0f))
        return invalid(e);
    return value;
}

static float expr_product(struct expression *e)
{
    float value = expr_unary(e);
    while (e->valid) {
        space(e);
        char op = *e->next;
        if (op == '/' || op == '%' || op == '*')
            ++e->next;
        else if (op != '(' && !letter(op))
            break;
        else
            op = '*';
        float rhs = expr_unary(e);
        if (op == '*')
            value *= rhs;
        else if (!rhs)
            return invalid(e);
        else if (op == '%') {
            float quotient = value / rhs;
            if (magnitude(quotient) >= 2000000000.0f)
                return invalid(e);
            value -= (int)quotient * rhs;
        } else {
            value /= rhs;
        }
    }
    return value;
}

static float expr_sum(struct expression *e)
{
    float value = expr_product(e);
    while (e->valid) {
        space(e);
        char op = *e->next;
        if (op != '+' && op != '-')
            break;
        ++e->next;
        float rhs = expr_product(e);
        value += op == '+' ? rhs : -rhs;
    }
    return value;
}

static bool evaluate(const char *text, float x, float *out)
{
    struct expression expression = {text, x, 0, true};
    float value = expr_sum(&expression);
    space(&expression);
    if (*expression.next || !expression.valid || !(magnitude(value) <= 1000000000.0f))
        return false;
    *out = value;
    return true;
}

static void expression_number(float value)
{
    bool negative = value < 0;
    value = magnitude(value);
    unsigned int whole = (unsigned)value;
    unsigned fraction = (unsigned)((value - whole) * 10000 + 0.5f);
    if (fraction == 10000) {
        ++whole;
        fraction = 0;
    }
    if (negative && (whole || fraction))
        put('-');
    number(whole);
    if (fraction) {
        put('.');
        for (unsigned place = 1000; place; place /= 10)
            put('0' + fraction / place % 10);
    }
}
