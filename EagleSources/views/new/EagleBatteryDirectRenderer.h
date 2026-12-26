#ifndef EAGLE_BATTERY_DIRECT_RENDERER_H
#define EAGLE_BATTERY_DIRECT_RENDERER_H

// Battery appearance only. Every write has a real getter/setter pair; this
// path never installs a class, method implementation, or synthetic getter.
enum { EagleBatteryDirectNativeText = 1 << 16, EagleBatteryDirectMoreSaved = 1 << 17 };
static const char *kEagleBatteryDirectSnapshot = "eagle.battery.direct.original.v1";
static const struct { const char *get; const char *set; } kEagleBatteryDirectColors[] = {
    {"fillColor", "setFillColor:"}, {"bodyColor", "setBodyColor:"},
    {"pinColor", "setPinColor:"}, {"boltColor", "setBoltColor:"},
    {"tintColor", "setTintColor:"}, {"textColor", "setTextColor:"},
    {"percentageColor", "setPercentageColor:"},
};

typedef struct {
    uint64_t view, layer, colors[7], shadowColor;
    unsigned mask;
    bool hasShows;
    BOOL shows, clips, masks;
    float opacity;
    CGFloat radius;
    CGSize offset;
} EagleBatteryDirectState;

static bool eagle_battery_direct_ready(RemoteCall *proc) {
    return proc && proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_battery_direct_pair(RemoteCall *proc, uint64_t object,
                                      const char *get, const char *set) {
    return object && eagle_cached_remote_responds(proc, object, get) &&
        eagle_cached_remote_responds(proc, object, set);
}

static bool eagle_battery_direct_object(RemoteCall *proc, uint64_t object,
                                        const char *get, uint64_t *out) {
    bool read = false;
    uint64_t value = eagle_main_read(proc, object, get, 0, 0, 0, 0, &read);
    if (out) *out = value;
    return read && eagle_battery_direct_ready(proc);
}

static bool eagle_battery_direct_equal(RemoteCall *proc, uint64_t actual, uint64_t expected) {
    return actual == expected || (actual && expected &&
        eagle_cached_safe_remote_msg(proc, actual, "isEqual:", expected, 0, 0, 0));
}

static uint64_t eagle_battery_direct_number(RemoteCall *proc, double value) {
    char text[64] = {0};
    snprintf(text, sizeof(text), "%.17g", value);
    return eagle_remote_decimal(proc, text);
}

static uint64_t eagle_battery_direct_dictionary_get(RemoteCall *proc, uint64_t dictionary,
                                                    const char *key) {
    return eagle_cached_safe_remote_msg(proc, dictionary, "objectForKey:",
        eagle_cached_NSString(proc, key), 0, 0, 0);
}

static bool eagle_battery_direct_dictionary_put(RemoteCall *proc, uint64_t dictionary,
                                                const char *key, uint64_t value) {
    if (!dictionary || !value) return false;
    eagle_cached_safe_remote_msg(proc, dictionary, "setObject:forKey:", value,
        eagle_cached_NSString(proc, key), 0, 0);
    return eagle_battery_direct_ready(proc) &&
        eagle_battery_direct_dictionary_get(proc, dictionary, key) == value;
}

static bool eagle_battery_direct_capture(RemoteCall *proc, uint64_t view,
                                         EagleBatteryDirectState *state) {
    if (!state || !view) return false;
    *state = (EagleBatteryDirectState){ .view = view };
    for (size_t index = 0; index < 7; index++) {
        if (!eagle_battery_direct_pair(proc, view, kEagleBatteryDirectColors[index].get,
            kEagleBatteryDirectColors[index].set)) continue;
        if (!eagle_battery_direct_object(proc, view, kEagleBatteryDirectColors[index].get,
            &state->colors[index])) return false;
        state->mask |= 1u << index;
    }
    state->hasShows = eagle_battery_direct_pair(proc, view, "showsPercentage", "setShowsPercentage:");
    if (state->hasShows && !eagle_main_get_struct(proc, view, "showsPercentage",
        &state->shows, sizeof(state->shows))) return false;
    if (!eagle_battery_direct_pair(proc, view, "clipsToBounds", "setClipsToBounds:") ||
        !eagle_main_get_struct(proc, view, "clipsToBounds", &state->clips, sizeof(state->clips)) ||
        !eagle_battery_direct_object(proc, view, "layer", &state->layer) || !state->layer) return false;
    uint64_t layer = state->layer;
    if (!eagle_battery_direct_pair(proc, layer, "shadowColor", "setShadowColor:") ||
        !eagle_battery_direct_pair(proc, layer, "shadowOpacity", "setShadowOpacity:") ||
        !eagle_battery_direct_pair(proc, layer, "shadowRadius", "setShadowRadius:") ||
        !eagle_battery_direct_pair(proc, layer, "shadowOffset", "setShadowOffset:") ||
        !eagle_battery_direct_pair(proc, layer, "masksToBounds", "setMasksToBounds:") ||
        !eagle_battery_direct_object(proc, layer, "shadowColor", &state->shadowColor) ||
        !eagle_main_get_struct(proc, layer, "shadowOpacity", &state->opacity, sizeof(state->opacity)) ||
        !eagle_main_get_struct(proc, layer, "shadowRadius", &state->radius, sizeof(state->radius)) ||
        !eagle_main_get_struct(proc, layer, "shadowOffset", &state->offset, sizeof(state->offset)) ||
        !eagle_main_get_struct(proc, layer, "masksToBounds", &state->masks, sizeof(state->masks))) return false;
    return eagle_battery_direct_ready(proc) && isfinite(state->opacity) &&
        isfinite(state->radius) && isfinite(state->offset.width) && isfinite(state->offset.height);
}

// The dictionary owns the exact original objects, including nil via NSNull.
// Numeric values are decimal round trips of the real typed getters.
static uint64_t eagle_battery_direct_encode(RemoteCall *proc, EagleBatteryDirectState state) {
    uint64_t dictionary = eagle_cached_safe_remote_msg(proc,
        eagle_cached_class(proc, "NSMutableDictionary"), "new", 0, 0, 0, 0);
    uint64_t null = eagle_cached_safe_remote_msg(proc,
        eagle_cached_class(proc, "NSNull"), "null", 0, 0, 0, 0);
    if (!dictionary || !null) {
        if (dictionary && eagle_battery_direct_ready(proc)) RemoteArbCall(proc, objc_release, dictionary);
        return 0;
    }
    bool okay = true;
    for (size_t index = 0; index < 7 && okay; index++) if (state.mask & (1u << index)) {
        okay = eagle_battery_direct_dictionary_put(proc, dictionary,
            kEagleBatteryDirectColors[index].get, state.colors[index] ?: null);
    }
    const char *keys[] = {"mask", "hasShows", "shows", "clips", "masks", "opacity", "radius", "offsetX", "offsetY"};
    double values[] = {state.mask, state.hasShows, state.shows, state.clips, state.masks,
        state.opacity, state.radius, state.offset.width, state.offset.height};
    for (size_t index = 0; index < 9 && okay; index++) {
        okay = eagle_battery_direct_dictionary_put(proc, dictionary, keys[index],
            eagle_battery_direct_number(proc, values[index]));
    }
    okay = okay && eagle_battery_direct_dictionary_put(proc, dictionary,
        "shadowColor", state.shadowColor ?: null);
    if (!okay) {
        if (eagle_battery_direct_ready(proc)) RemoteArbCall(proc, objc_release, dictionary);
        return 0;
    }
    return dictionary;
}

static bool eagle_battery_direct_decode(RemoteCall *proc, uint64_t view, uint64_t dictionary,
                                         EagleBatteryDirectState *state) {
    if (!dictionary || !state || !view) return false;
    *state = (EagleBatteryDirectState){ .view = view };
    const char *keys[] = {"mask", "hasShows", "shows", "clips", "masks", "opacity", "radius", "offsetX", "offsetY"};
    double values[9] = {0};
    for (size_t index = 0; index < 9; index++) {
        uint64_t number = eagle_battery_direct_dictionary_get(proc, dictionary, keys[index]);
        if (!number || !eagle_main_get_struct(proc, number, "doubleValue", &values[index], sizeof(double)) ||
            !isfinite(values[index])) return false;
    }
    state->mask = (unsigned)values[0]; state->hasShows = values[1] != 0;
    state->shows = values[2] != 0; state->clips = values[3] != 0; state->masks = values[4] != 0;
    state->opacity = (float)values[5]; state->radius = values[6];
    state->offset = CGSizeMake(values[7], values[8]);
    uint64_t null = eagle_cached_safe_remote_msg(proc, eagle_cached_class(proc, "NSNull"), "null", 0, 0, 0, 0);
    for (size_t index = 0; index < 7; index++) if (state->mask & (1u << index)) {
        uint64_t value = eagle_battery_direct_dictionary_get(proc, dictionary, kEagleBatteryDirectColors[index].get);
        if (!value || !eagle_battery_direct_pair(proc, view,
            kEagleBatteryDirectColors[index].get, kEagleBatteryDirectColors[index].set)) return false;
        state->colors[index] = value == null ? 0 : value;
    }
    uint64_t shadow = eagle_battery_direct_dictionary_get(proc, dictionary, "shadowColor");
    if (!shadow || !eagle_battery_direct_object(proc, view, "layer", &state->layer) || !state->layer) return false;
    state->shadowColor = shadow == null ? 0 : shadow;
    return (state->mask & ~127u) == 0 && eagle_battery_direct_ready(proc);
}

static void eagle_battery_direct_refresh(RemoteCall *proc, uint64_t view) {
    const char *selectors[] = {"_updateBodyColors", "_updateFillColor", "_updateBatteryFillColor",
        "_updateBolt", "_updatePercentage", "setNeedsDisplay", "setNeedsLayout", "layoutIfNeeded"};
    for (size_t index = 0; index < 8 && eagle_battery_direct_ready(proc); index++) {
        if (eagle_cached_remote_responds(proc, view, selectors[index]))
            eagle_main_send(proc, view, selectors[index], 0, 0, 0, 0);
    }
}

static bool eagle_battery_direct_state_matches(RemoteCall *proc, EagleBatteryDirectState state) {
    for (size_t index = 0; index < 7; index++) if (state.mask & (1u << index)) {
        uint64_t actual = 0;
        if (!eagle_battery_direct_object(proc, state.view, kEagleBatteryDirectColors[index].get, &actual) ||
            !eagle_battery_direct_equal(proc, actual, state.colors[index])) return false;
    }
    BOOL value = NO;
    if (state.hasShows && (!eagle_main_get_struct(proc, state.view, "showsPercentage", &value, sizeof(value)) ||
        value != state.shows)) return false;
    if (!eagle_main_get_struct(proc, state.view, "clipsToBounds", &value, sizeof(value)) || value != state.clips) return false;
    uint64_t actual = 0;
    float opacity = -1;
    CGFloat radius = -1;
    CGSize offset = CGSizeZero;
    return eagle_battery_direct_object(proc, state.layer, "shadowColor", &actual) &&
        eagle_battery_direct_equal(proc, actual, state.shadowColor) &&
        eagle_main_get_struct(proc, state.layer, "shadowOpacity", &opacity, sizeof(opacity)) && opacity == state.opacity &&
        eagle_main_get_struct(proc, state.layer, "shadowRadius", &radius, sizeof(radius)) && radius == state.radius &&
        eagle_main_get_struct(proc, state.layer, "shadowOffset", &offset, sizeof(offset)) && CGSizeEqualToSize(offset, state.offset) &&
        eagle_main_get_struct(proc, state.layer, "masksToBounds", &value, sizeof(value)) && value == state.masks &&
        eagle_battery_direct_ready(proc);
}

static bool eagle_battery_direct_restore_state(RemoteCall *proc, EagleBatteryDirectState state) {
    bool sent = true;
    for (size_t index = 0; index < 7 && sent; index++) if (state.mask & (1u << index)) {
        sent = eagle_main_send(proc, state.view, kEagleBatteryDirectColors[index].set, state.colors[index], 0, 0, 0);
    }
    if (state.hasShows) sent = sent && eagle_main_send(proc, state.view, "setShowsPercentage:", state.shows, 0, 0, 0);
    sent = sent && eagle_main_send(proc, state.view, "setClipsToBounds:", state.clips, 0, 0, 0) &&
        eagle_main_send(proc, state.layer, "setShadowColor:", state.shadowColor, 0, 0, 0) &&
        eagle_main_set_struct(proc, state.layer, "setShadowOpacity:", &state.opacity, sizeof(state.opacity)) &&
        eagle_main_set_struct(proc, state.layer, "setShadowRadius:", &state.radius, sizeof(state.radius)) &&
        eagle_main_set_size(proc, state.layer, "setShadowOffset:", state.offset) &&
        eagle_main_send(proc, state.layer, "setMasksToBounds:", state.masks, 0, 0, 0);
    if (!sent) return false;
    eagle_battery_direct_refresh(proc, state.view);
    return eagle_battery_direct_state_matches(proc, state);
}

static bool eagle_battery_direct_text_visible(RemoteCall *proc, uint64_t view) {
    if (!eagle_cached_remote_responds(proc, view, "_batteryTextColor")) return false;
    uint64_t color = 0;
    if (!eagle_battery_direct_object(proc, view, "_batteryTextColor", &color) || !color) return false;
    uint64_t cg = eagle_main_msg(proc, color, "CGColor", 0, 0, 0, 0);
    uint64_t ciClass = eagle_cached_class(proc, "CIColor");
    uint64_t ci = cg && ciClass ? eagle_main_msg(proc, ciClass, "colorWithCGColor:", cg, 0, 0, 0) : 0;
    CGFloat alpha = 0;
    return ci && eagle_main_get_struct(proc, ci, "alpha", &alpha, sizeof(alpha)) && isfinite(alpha) && alpha >= 0.95;
}

static bool eagle_battery_direct_capable(RemoteCall *proc, EagleBatteryDirectState state, int style) {
    unsigned required = style == 1 ? 1u : 15u;
    if ((state.mask & required) != required ||
        !eagle_cached_remote_responds(proc, state.view, "_batteryFillColor")) return false;
    if (style >= 2 && !eagle_cached_remote_responds(proc, state.view, "_batteryUnfilledColor")) return false;
    if (style == 4) {
        uint64_t ciClass = eagle_cached_class(proc, "CIColor");
        if (!state.hasShows || !eagle_cached_remote_responds(proc, state.view, "_batteryTextColor") ||
            !ciClass || !eagle_cached_remote_responds(proc, ciClass, "colorWithCGColor:")) return false;
    }
    return true;
}

static bool eagle_battery_direct_apply_state(RemoteCall *proc, EagleBatteryDirectState *expected,
                                             uint64_t color, uint64_t clear, int style, bool *nativeText) {
    uint64_t shapeColor = style == 4 ? clear : color;
    size_t count = style == 1 ? 1 : 4;
    for (size_t index = 0; index < count; index++) {
        if (!eagle_main_send(proc, expected->view, kEagleBatteryDirectColors[index].set, shapeColor, 0, 0, 0)) return false;
        expected->colors[index] = shapeColor;
    }
    size_t textIndex = (expected->mask & (1u << 5)) ? 5 : 6;
    uint64_t originalText = expected->colors[textIndex];
    if (style == 4) {
        if (!eagle_main_send(proc, expected->view, "setShowsPercentage:", 1, 0, 0, 0)) return false;
        expected->shows = YES;
        if (expected->mask & (1u << textIndex)) {
            if (!eagle_main_send(proc, expected->view, kEagleBatteryDirectColors[textIndex].set, color, 0, 0, 0)) return false;
            expected->colors[textIndex] = color;
        }
    }
    {
        expected->shadowColor = eagle_main_msg(proc, color, "CGColor", 0, 0, 0, 0);
        expected->opacity = (float)eagle_aura_shadow_opacity(2, 0.95);
        expected->radius = style == 3 ? 6 : 3;
        expected->offset = CGSizeZero;
        expected->clips = NO; expected->masks = NO;
        if (!expected->shadowColor ||
            !eagle_main_send(proc, expected->layer, "setShadowColor:", expected->shadowColor, 0, 0, 0) ||
            !eagle_main_set_struct(proc, expected->layer, "setShadowOpacity:", &expected->opacity, sizeof(expected->opacity)) ||
            !eagle_main_set_struct(proc, expected->layer, "setShadowRadius:", &expected->radius, sizeof(expected->radius)) ||
            !eagle_main_set_size(proc, expected->layer, "setShadowOffset:", CGSizeZero) ||
            !eagle_main_send(proc, expected->view, "setClipsToBounds:", 0, 0, 0, 0) ||
            !eagle_main_send(proc, expected->layer, "setMasksToBounds:", 0, 0, 0, 0)) return false;
    }
    eagle_battery_direct_refresh(proc, expected->view);
    if (style == 4 && (expected->mask & (1u << textIndex))) {
        uint64_t actualText = 0;
        if (!eagle_battery_direct_object(proc, expected->view, "_batteryTextColor", &actualText)) return false;
        if (!eagle_battery_direct_equal(proc, actualText, color)) {
            // A writable property does not establish that UIKit uses it for
            // the drawn number. Keep native text instead of claiming color.
            if (!eagle_main_send(proc, expected->view, kEagleBatteryDirectColors[textIndex].set,
                originalText, 0, 0, 0)) return false;
            expected->colors[textIndex] = originalText;
            if (nativeText) *nativeText = true;
            eagle_battery_direct_refresh(proc, expected->view);
        }
    }
    return eagle_battery_direct_state_matches(proc, *expected);
}

static bool eagle_battery_direct_verify_drawing(RemoteCall *proc, EagleBatteryDirectState state,
                                                uint64_t color, uint64_t clear, int style, bool nativeText) {
    uint64_t expected = style == 4 ? clear : color;
    uint64_t actual = 0;
    bool ready = eagle_battery_direct_object(proc, state.view, "_batteryFillColor", &actual) &&
        eagle_battery_direct_equal(proc, actual, expected);
    if (style >= 2) ready = ready &&
        eagle_battery_direct_object(proc, state.view, "_batteryUnfilledColor", &actual) &&
        eagle_battery_direct_equal(proc, actual, expected);
    if (style == 4) ready = ready && eagle_battery_direct_text_visible(proc, state.view);
    if (style == 4 && !nativeText) ready = ready &&
        eagle_battery_direct_object(proc, state.view, "_batteryTextColor", &actual) &&
        eagle_battery_direct_equal(proc, actual, color);
    return ready && eagle_battery_direct_ready(proc);
}

int eagle_set_battery_aura_direct(RemoteCall *proc, int red, int green, int blue, int style) {
    @autoreleasepool {
    if (!eagle_battery_direct_ready(proc)) return -23;
    if (style < 0 || style > 4) return -3;
    NSInteger major = rc_runtime_ios_major_version();
    if (major != 17 && major != 18) return -5;
    if (!proc.creatingExtraThread) return -4;
    EagleRuntimeOperationScope operation __attribute__((cleanup(eagle_runtime_operation_leave))) = eagle_runtime_operation_enter(proc);
    (void)operation;
    // Own one live drawable at a time. This is the Home/SpringBoard battery,
    // not a global rewrite of every app's independently drawn status bar.
    enum { capacity = 1, candidateCapacity = 8 };
    uint64_t views[capacity] = {0}, snapshots[capacity] = {0};
    uint64_t candidateLeases[candidateCapacity] = {0}, selectedWindow = 0;
    bool hadOriginal[capacity] = {0}, modified[capacity] = {0};
    EagleBatteryDirectState before[capacity] = {0}, original[capacity] = {0}, expected[capacity] = {0};
    int owned = 0, count = 0, result = -11, restoredCount = 0;
    bool nativeText = false, restoreScope = false;
    @try {
        EagleBatteryDiscovery discovery = {0};
        uint64_t candidates[candidateCapacity] = {0};
        int candidateCount = eagle_collect_battery_views(proc, candidates, candidateCapacity, &discovery);
        if (candidateCount <= 0) return discovery.wrapperCount ? -8 : -2;
        int selected = -1, bestScore = -1;
        bool moreSaved = false;
        for (int index = 0; index < candidateCount; index++) {
            uint64_t lease = eagle_main_msg(proc, candidates[index], "retain", 0, 0, 0, 0);
            if (!lease) return -24;
            candidateLeases[index] = lease;
            candidates[index] = lease;
            uint64_t saved = eagle_battery_original_value(proc, candidates[index], kEagleBatteryDirectSnapshot);
            if (style == 0) {
                if (saved && selected < 0) selected = index;
                else if (saved) moreSaved = true;
                continue;
            }
            uint64_t window = 0;
            BOOL hidden = YES, windowHidden = YES;
            CGRect bounds = CGRectZero;
            bool read = eagle_battery_direct_object(proc, candidates[index], "window", &window) &&
                eagle_main_get_struct(proc, candidates[index], "isHidden", &hidden, sizeof(hidden)) &&
                eagle_main_get_struct(proc, candidates[index], "bounds", &bounds, sizeof(bounds));
            if (window) read = read && eagle_main_get_struct(proc, window, "isHidden", &windowHidden, sizeof(windowHidden));
            if (!read || !window || !isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
                bounds.size.width <= 0 || bounds.size.height <= 0) continue;
            int score = (!hidden ? 2 : 0) + (!windowHidden ? 1 : 0);
            if (score > bestScore) { bestScore = score; selected = index; selectedWindow = window; }
        }
        if (selected < 0) return style == 0 ? 0 : -8;
        views[0] = candidates[selected]; count = 1;
        if (style == 0) { eagle_cleanup_scope_begin(proc); restoreScope = true; result = 0; }
        for (int index = 0; index < count; index++) {
            uint64_t retained = eagle_main_msg(proc, views[index], "retain", 0, 0, 0, 0);
            if (!retained) { result = -24; break; }
            views[index] = retained; owned++;
            uint64_t saved = eagle_battery_original_value(proc, retained, kEagleBatteryDirectSnapshot);
            hadOriginal[index] = saved != 0;
            if (style == 0) {
                if (!saved) continue;
                if (!eagle_battery_direct_decode(proc, retained, saved, &original[index]) ||
                    !eagle_battery_direct_restore_state(proc, original[index])) { result = -24; break; }
                eagle_battery_associate(proc, retained, kEagleBatteryDirectSnapshot, 0);
                if (eagle_battery_original_value(proc, retained, kEagleBatteryDirectSnapshot)) { result = -24; break; }
                restoredCount++;
                result = restoredCount;
                continue;
            }
            if (!eagle_battery_direct_capture(proc, retained, &before[index]) ||
                !eagle_battery_direct_capable(proc, before[index], style)) { result = style == 4 ? -12 : -11; break; }
            snapshots[index] = eagle_battery_direct_encode(proc, before[index]);
            if (!snapshots[index]) { result = -24; break; }
            original[index] = before[index];
            if (saved && !eagle_battery_direct_decode(proc, retained, saved, &original[index])) { result = -24; break; }
            if (style == 4 && !(before[index].mask & ((1u << 5) | (1u << 6)))) nativeText = true;
            result = index + 1;
        }
        if (style == 0) {
            if (owned == count && result != -24) result = restoredCount | (moreSaved ? EagleBatteryDirectMoreSaved : 0);
        } else if (owned == count && result > 0) {
            uint64_t color = eagle_dock_palette_color(proc, MAX(0, MIN(red, 255)), MAX(0, MIN(green, 255)), MAX(0, MIN(blue, 255)));
            uint64_t clear = eagle_main_msg(proc, eagle_cached_class(proc, "UIColor"), "clearColor", 0, 0, 0, 0);
            if (!color || !clear) result = -6;
            for (int index = 0; index < count && result > 0; index++) {
                if (!hadOriginal[index]) {
                    eagle_battery_associate(proc, views[index], kEagleBatteryDirectSnapshot, snapshots[index]);
                    if (eagle_battery_original_value(proc, views[index], kEagleBatteryDirectSnapshot) != snapshots[index]) { result = -24; break; }
                }
                modified[index] = true;
                expected[index] = original[index];
                if ((hadOriginal[index] && !eagle_battery_direct_restore_state(proc, original[index])) ||
                    !eagle_battery_direct_apply_state(proc, &expected[index], color, clear, style, &nativeText) ||
                    !eagle_battery_direct_verify_drawing(proc, expected[index], color, clear, style, nativeText)) result = -10;
            }
            if (result > 0) {
                usleep(60 * 1000);
                for (int index = 0; index < count && result > 0; index++) {
                    if (!eagle_battery_direct_state_matches(proc, expected[index]) ||
                        !eagle_battery_direct_verify_drawing(proc, expected[index], color, clear, style, nativeText)) result = -10;
                }
            }
            if (result > 0) {
                uint64_t currentWindow = 0;
                if (!eagle_battery_direct_object(proc, views[0], "window", &currentWindow) ||
                    currentWindow != selectedWindow) result = -10;
            }
            if (result > 0) result = count | (nativeText ? EagleBatteryDirectNativeText : 0);
        }
    } @catch (NSException *exception) {
        (void)exception;
        result = -24;
    } @finally {
        if (restoreScope) eagle_cleanup_scope_end(proc);
        if (style != 0 && result < 0) {
            eagle_cleanup_scope_begin(proc);
            bool rolledBack = true;
            for (int index = 0; index < owned; index++) if (modified[index]) {
                bool restored = eagle_battery_direct_ready(proc) && eagle_battery_direct_restore_state(proc, before[index]);
                rolledBack = restored && rolledBack;
                if (restored && !hadOriginal[index]) eagle_battery_associate(proc, views[index], kEagleBatteryDirectSnapshot, 0);
            }
            if (!rolledBack || !eagle_battery_direct_ready(proc) || gEagleRuntimeCache.cleanupBudgetExceeded) result = -24;
            eagle_cleanup_scope_end(proc);
        }
        for (int index = 0; index < owned; index++) if (eagle_battery_direct_ready(proc)) {
            if (snapshots[index]) RemoteArbCall(proc, objc_release, snapshots[index]);
            RemoteArbCall(proc, objc_release, views[index]);
        }
        for (size_t index = 0; index < candidateCapacity; index++) {
            if (candidateLeases[index] && eagle_battery_direct_ready(proc))
                RemoteArbCall(proc, objc_release, candidateLeases[index]);
        }
    }
    eagle_battery_trace("direct.result", "style=%d result=%d nativeText=%d hooks=none", style, result, nativeText);
    return result;
    }
}

#endif
