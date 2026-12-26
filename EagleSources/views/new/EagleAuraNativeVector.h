#ifndef EAGLE_AURA_NATIVE_VECTOR_H
#define EAGLE_AURA_NATIVE_VECTOR_H

// HISTORICAL: the vector implementation evaluated in builds 112–119.
// The active Island renderer no longer includes this header. Its current
// implementation uses locally generated frames and the existing contents
// pipeline; see EagleAuraSignatureFrames and verify_eagle_aura_signature_contents.py.
// Kept for the recorded 118/119 investigation, not as an active effect path.
// Originally included after the Island renderer's Foundation/CA helpers.
// This effect owns one CAShapeLayer under Eagle's staging view. It never
// changes Apple's view geometry and does not load image or video resources.
static const char *kEagleSignatureStrokeName = "eagle.aura.signature.stroke";
static const char *kEagleSignaturePhaseKey = "eagle.aura.signature.phase";
static const char *kEagleSignatureStrokeKey = "eagle.aura.signature.strokeColor";
static const char *kEagleSignatureBodyKey = "eagle.aura.signature.bodyColor";

static bool eagle_signature_vector_ready(RemoteCall *proc) {
    return proc && proc.healthy && !proc.lastCallTimedOut;
}

// Stop an Eagle base-style operation at its first failed ordinary setter.
// A later stage must never overwrite the useful failure checkpoint.
static bool eagle_signature_base_setter_ready(RemoteCall *proc, const char *step,
                                               const char *selector, bool sent) {
    bool ready = sent && eagle_signature_vector_ready(proc);
    eagle_island_trace("signature.base", "phase=end result=%s step=%s selector=%s",
        ready ? "ready" : "failed", step, selector);
    return ready;
}

// Only detached, operation-owned CA/Foundation objects use this scalar path.
// Live hierarchy attachment and animation installation use eagle_main_send.
static bool eagle_signature_vector_send(RemoteCall *proc, uint64_t object,
                                         const char *selector, uint64_t a0) {
    if (!eagle_signature_vector_ready(proc) || !object ||
        !eagle_cached_remote_responds(proc, object, selector)) return false;
    eagle_island_trace("signature.setter", "phase=begin selector=%s", selector);
    remote_msg(proc, object, eagle_cached_sel(proc, selector), a0, 0, 0, 0);
    bool ready = eagle_signature_vector_ready(proc);
    eagle_island_trace("signature.setter", "phase=end selector=%s result=%s", selector, ready ? "ready" : "failed");
    return ready;
}

static void eagle_signature_vector_release(RemoteCall *proc, uint64_t object) {
    if (object && eagle_signature_vector_ready(proc)) RemoteArbCall(proc, objc_release, object);
}

static bool eagle_signature_vector_number_is(RemoteCall *proc, uint64_t object,
                                              const char *key, const char *expected) {
    uint64_t property = eagle_cached_NSString(proc, key);
    uint64_t value = property ? eagle_cached_safe_remote_msg(
        proc, object, "valueForKey:", property, 0, 0, 0) : 0;
    uint64_t number = eagle_remote_decimal(proc, expected);
    return value && number && eagle_cached_safe_remote_msg(
        proc, value, "isEqualToNumber:", number, 0, 0, 0) &&
        eagle_signature_vector_ready(proc);
}

static bool eagle_signature_vector_objects_equal(RemoteCall *proc,
                                                  uint64_t first, uint64_t second) {
    return first && second && (first == second || eagle_cached_safe_remote_msg(
        proc, first, "isEqual:", second, 0, 0, 0)) && eagle_signature_vector_ready(proc);
}

// Every UIColor belongs to this bounded drawing operation. Its CGColor is
// borrowed only while that owner remains retained. Resolve the palette once
// through the existing UI route, before the mutation's critical reserve.
enum {
    EagleSignatureDarkGray, EagleSignatureGray, EagleSignatureBlack,
    EagleSignatureWhite, EagleSignatureLightGray, EagleSignatureColorCount
};
typedef struct {
    __unsafe_unretained RemoteCall *proc;
    uint64_t owners[EagleSignatureColorCount];
    uint64_t colors[EagleSignatureColorCount];
    bool ready;
} EagleSignatureVectorPalette;

static void eagle_signature_palette_leave(EagleSignatureVectorPalette *palette) {
    if (!palette) return;
    for (size_t index = 0; index < EagleSignatureColorCount; index++) {
        eagle_signature_vector_release(palette->proc, palette->owners[index]);
        palette->owners[index] = 0;
        palette->colors[index] = 0;
    }
    palette->ready = false;
}

static bool eagle_signature_palette_acquire(RemoteCall *proc,
                                             EagleSignatureVectorPalette *palette) {
    if (!palette || palette->ready || !eagle_signature_vector_ready(proc)) return false;
    palette->proc = proc;
    const char *names[] = {"darkGrayColor", "grayColor", "blackColor", "whiteColor", "lightGrayColor"};
    uint64_t colorClass = eagle_cached_class(proc, "UIColor");
    if (!colorClass) {
        eagle_island_trace("signature.palette", "result=failed step=class");
        return false;
    }
    for (size_t index = 0; index < EagleSignatureColorCount; index++) {
        uint64_t color = eagle_island_ui_msg(proc, colorClass, names[index], 0, 0, 0, 0);
        if (!color || !eagle_signature_vector_ready(proc)) {
            eagle_island_trace("signature.palette", "result=failed role=%s step=color", names[index]);
            return false;
        }
        uint64_t owner = eagle_island_ui_msg(proc, color, "retain", 0, 0, 0, 0);
        if (!owner || !eagle_signature_vector_ready(proc)) {
            eagle_island_trace("signature.palette", "result=failed role=%s step=retain", names[index]);
            return false;
        }
        palette->owners[index] = owner;
        palette->colors[index] = eagle_island_ui_msg(proc, owner, "CGColor", 0, 0, 0, 0);
        if (!palette->colors[index] || !eagle_signature_vector_ready(proc)) {
            eagle_island_trace("signature.palette", "result=failed role=%s step=cgcolor", names[index]);
            return false;
        }
    }
    palette->ready = true;
    eagle_island_trace("signature.palette", "result=ready colors=5 owned=1");
    return true;
}

static bool eagle_signature_palette_ready(RemoteCall *proc,
                                           const EagleSignatureVectorPalette *palette) {
    if (!palette || !palette->ready || palette->proc != proc ||
        !eagle_signature_vector_ready(proc)) return false;
    for (size_t index = 0; index < EagleSignatureColorCount; index++) {
        if (!palette->owners[index] || !palette->colors[index]) return false;
    }
    return true;
}

// Returned shape is borrowed from the exact staging view's layer. A duplicate
// name or unexpected class is an ambiguous state and is rejected.
static uint64_t eagle_signature_vector_shape(RemoteCall *proc, uint64_t baseLayer) {
    bool layersRead = false;
    uint64_t layers = eagle_main_read(proc, baseLayer, "sublayers", 0, 0, 0, 0, &layersRead);
    if (!layersRead) return 0;
    uint64_t count = layers ? eagle_cached_safe_remote_msg(proc, layers, "count", 0, 0, 0, 0) : 0;
    if (count > 8 || !eagle_signature_vector_ready(proc)) return 0;
    uint64_t name = eagle_cached_NSString(proc, kEagleSignatureStrokeName);
    uint64_t shapeClass = eagle_cached_class(proc, "CAShapeLayer");
    uint64_t result = 0;
    for (uint64_t index = 0; index < count; index++) {
        uint64_t child = eagle_cached_safe_remote_msg(proc, layers, "objectAtIndex:", index, 0, 0, 0);
        uint64_t childName = child ? eagle_cached_safe_remote_msg(proc, child, "name", 0, 0, 0, 0) : 0;
        if (!eagle_signature_vector_objects_equal(proc, childName, name)) continue;
        if (result || !shapeClass || !eagle_cached_safe_remote_msg(
                proc, child, "isKindOfClass:", shapeClass, 0, 0, 0)) return 0;
        result = child;
    }
    return eagle_signature_vector_ready(proc) ? result : 0;
}

// UIBezierPath's secure archive carries geometry, not pixels. An owned decoder
// keeps its decoded root alive across autorelease boundaries;
// CAShapeLayer copies the CGPath before the decoder is released. No CGRect+
// CGFloat remote constructor, historical spatial bridge or custom class is used.
static bool eagle_signature_vector_set_path(RemoteCall *proc, uint64_t shape, CGRect bounds) {
    eagle_island_trace("signature.path", "phase=begin step=archive selector=archivedDataWithRootObject:requiringSecureCoding:error:");
    CGRect pathRect = CGRectInset(CGRectMake(0, 0, bounds.size.width, bounds.size.height), 2, 2);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:pathRect
                                                cornerRadius:pathRect.size.height / 2.0];
    NSError *archiveError = nil;
    NSData *bytes = [NSKeyedArchiver archivedDataWithRootObject:path
                                      requiringSecureCoding:YES error:&archiveError];
    if (archiveError || bytes.length == 0 || bytes.length > 16384) {
        eagle_island_trace("signature.path", "result=failed step=archive");
        return false;
    }
    eagle_island_trace("signature.path", "phase=end step=archive result=ready");
    uint64_t buffer = 0, data = 0, decoder = 0;
    const char *pathStep = "transfer";
    bool pathReady = false;
    @try {
        eagle_island_trace("signature.path", "phase=begin step=transfer selector=initWithBytes:length:");
        buffer = RemoteArbCall(proc, malloc, (uint64_t)bytes.length);
        if (!buffer || ![proc remote_write:buffer from:bytes.bytes size:bytes.length]) return false;
        uint64_t allocation = eagle_cached_safe_remote_msg(
            proc, eagle_cached_class(proc, "NSData"), "alloc", 0, 0, 0, 0);
        data = allocation ? eagle_cached_safe_remote_msg(
            proc, allocation, "initWithBytes:length:", buffer, (uint64_t)bytes.length, 0, 0) : 0;
        RemoteArbCall(proc, free, buffer);
        buffer = 0;
        if (!data || !eagle_signature_vector_ready(proc)) return false;
        eagle_island_trace("signature.path", "phase=end step=transfer result=ready");
        pathStep = "decoder";
        eagle_island_trace("signature.path", "phase=begin step=decoder selector=initForReadingFromData:error:");
        allocation = eagle_cached_safe_remote_msg(
            proc, eagle_cached_class(proc, "NSKeyedUnarchiver"), "alloc", 0, 0, 0, 0);
        decoder = allocation ? eagle_cached_safe_remote_msg(
            proc, allocation, "initForReadingFromData:error:", data, 0, 0, 0) : 0;
        if (!decoder || !eagle_signature_vector_ready(proc) ||
            !eagle_signature_vector_send(proc, decoder, "setRequiresSecureCoding:", 1) ||
            !eagle_signature_vector_send(proc, decoder, "setDecodingFailurePolicy:",
                NSDecodingFailurePolicySetErrorAndReturn) ||
            !eagle_cached_safe_remote_msg(proc, decoder, "requiresSecureCoding", 0, 0, 0, 0)) return false;
        eagle_island_trace("signature.path", "phase=end step=decoder result=ready");
        pathStep = "decode";
        eagle_island_trace("signature.path", "phase=begin step=decode selector=decodeTopLevelObjectOfClass:forKey:error:");
        uint64_t rootKey = eagle_cached_NSString(proc, NSKeyedArchiveRootObjectKey.UTF8String);
        uint64_t decoded = eagle_cached_safe_remote_msg(proc, decoder,
            "decodeTopLevelObjectOfClass:forKey:error:",
            eagle_cached_class(proc, "UIBezierPath"), rootKey, 0, 0);
        eagle_island_trace("signature.path", "phase=end step=decode result=%s", decoded ? "ready" : "failed");
        pathStep = "path-copy";
        eagle_island_trace("signature.path", "phase=begin step=path-copy selector=CGPath/setPath:");
        uint64_t cgPath = decoded ? eagle_cached_safe_remote_msg(proc, decoded, "CGPath", 0, 0, 0, 0) : 0;
        bool configured = cgPath && eagle_signature_vector_send(proc, shape, "setPath:", cgPath);
        if (!eagle_signature_vector_ready(proc)) return false;
        eagle_cached_safe_remote_msg(proc, decoder, "finishDecoding", 0, 0, 0, 0);
        pathReady = configured && eagle_signature_vector_ready(proc);
        return pathReady;
    } @finally {
        eagle_island_trace("signature.path", "result=%s step=%s", pathReady ? "ready" : "failed", pathStep);
        if (buffer && eagle_signature_vector_ready(proc)) RemoteArbCall(proc, free, buffer);
        eagle_signature_vector_release(proc, decoder);
        eagle_signature_vector_release(proc, data);
    }
}

static uint64_t eagle_signature_vector_new_array(RemoteCall *proc, uint64_t capacity) {
    uint64_t allocation = eagle_cached_safe_remote_msg(
        proc, eagle_cached_class(proc, "NSMutableArray"), "alloc", 0, 0, 0, 0);
    return allocation ? eagle_cached_safe_remote_msg(
        proc, allocation, "initWithCapacity:", capacity, 0, 0, 0) : 0;
}

static uint64_t eagle_signature_vector_new_animation(RemoteCall *proc, const char *className,
                                                     const char *keyPath) {
    uint64_t animation = eagle_cached_safe_remote_msg(
        proc, eagle_cached_class(proc, className), "new", 0, 0, 0, 0);
    uint64_t path = eagle_cached_NSString(proc, keyPath);
    uint64_t linear = eagle_cached_NSString(proc, "linear");
    uint64_t timing = eagle_cached_safe_remote_msg(proc,
        eagle_cached_class(proc, "CAMediaTimingFunction"), "functionWithName:", linear, 0, 0, 0);
    bool ready = animation && path && timing &&
        eagle_signature_vector_send(proc, animation, "setKeyPath:", path) &&
        eagle_signature_vector_send(proc, animation, "setTimingFunction:", timing) &&
        eagle_set_remote_decimal_value(proc, animation, "duration", "2.4") &&
        eagle_set_remote_decimal_value(proc, animation, "repeatCount", "999999");
    if (!ready) {
        eagle_signature_vector_release(proc, animation);
        return 0;
    }
    return animation;
}

static bool eagle_signature_vector_animation_is(RemoteCall *proc, uint64_t layer,
                                                 const char *key, const char *keyPath,
                                                 bool keyframes) {
    uint64_t name = eagle_cached_NSString(proc, key);
    // The body belongs to UIView's layer. The stroke is a private CAShapeLayer
    // owned only by this effect and its CA animation copies are plain objects.
    bool bodyLayer = strcmp(key, kEagleSignatureBodyKey) == 0;
    uint64_t animation = name ? (bodyLayer
        ? eagle_main_msg(proc, layer, "animationForKey:", name, 0, 0, 0)
        : eagle_cached_safe_remote_msg(proc, layer, "animationForKey:", name, 0, 0, 0)) : 0;
    uint64_t actualPath = animation ? eagle_cached_safe_remote_msg(
        proc, animation, "keyPath", 0, 0, 0, 0) : 0;
    if (!animation || !eagle_signature_vector_objects_equal(
            proc, actualPath, eagle_cached_NSString(proc, keyPath)) ||
        !eagle_signature_vector_number_is(proc, animation, "duration", "2.4") ||
        !eagle_signature_vector_number_is(proc, animation, "repeatCount", "999999")) return false;
    if (!keyframes) {
        return eagle_signature_vector_number_is(proc, animation, "fromValue", "0") &&
            eagle_signature_vector_number_is(proc, animation, "toValue", "-152");
    }
    uint64_t values = eagle_cached_safe_remote_msg(proc, animation, "values", 0, 0, 0, 0);
    uint64_t count = values ? eagle_cached_safe_remote_msg(proc, values, "count", 0, 0, 0, 0) : 0;
    uint64_t calculation = eagle_cached_safe_remote_msg(proc, animation, "calculationMode", 0, 0, 0, 0);
    return count == 3 && eagle_signature_vector_objects_equal(
        proc, calculation, eagle_cached_NSString(proc, "linear"));
}

static bool eagle_verify_signature_aura_vector(RemoteCall *proc, uint64_t baseLayer,
                                                const EagleSignatureVectorPalette *palette) {
    if (!eagle_signature_palette_ready(proc, palette) || !baseLayer) return false;
    uint64_t shape = eagle_signature_vector_shape(proc, baseLayer);
    if (!shape) return false;
    CGRect actualFrame = CGRectZero;
    uint64_t pattern = eagle_cached_safe_remote_msg(proc, shape, "lineDashPattern", 0, 0, 0, 0);
    uint64_t count = pattern ? eagle_cached_safe_remote_msg(proc, pattern, "count", 0, 0, 0, 0) : 0;
    uint64_t first = count == 2 ? eagle_cached_safe_remote_msg(proc, pattern, "objectAtIndex:", 0, 0, 0, 0) : 0;
    uint64_t second = count == 2 ? eagle_cached_safe_remote_msg(proc, pattern, "objectAtIndex:", 1, 0, 0, 0) : 0;
    bool frameReady = eagle_main_get_struct(proc, shape, "frame", &actualFrame, sizeof(actualFrame)) &&
        fabs(actualFrame.origin.x) <= 0.01 && fabs(actualFrame.origin.y) <= 0.01 &&
        fabs(actualFrame.size.width - 134) <= 0.5 && fabs(actualFrame.size.height - 44) <= 0.5;
    uint64_t strokeColor = eagle_cached_safe_remote_msg(proc, shape, "strokeColor", 0, 0, 0, 0);
    uint64_t backgroundColor = eagle_cached_safe_remote_msg(proc, baseLayer, "backgroundColor", 0, 0, 0, 0);
    uint64_t borderColor = eagle_cached_safe_remote_msg(proc, baseLayer, "borderColor", 0, 0, 0, 0);
    if (!frameReady || !eagle_cached_safe_remote_msg(proc, shape, "path", 0, 0, 0, 0) ||
        !eagle_signature_vector_objects_equal(proc, strokeColor, palette->colors[EagleSignatureWhite]) ||
        !eagle_signature_vector_objects_equal(proc, backgroundColor, palette->colors[EagleSignatureDarkGray]) ||
        !eagle_signature_vector_objects_equal(proc, borderColor, palette->colors[EagleSignatureBlack]) ||
        !eagle_signature_vector_number_is(proc, shape, "lineWidth", "3") ||
        !eagle_signature_vector_number_is(proc, baseLayer, "borderWidth", "3") ||
        !eagle_signature_vector_objects_equal(proc, first, eagle_remote_decimal(proc, "60")) ||
        !eagle_signature_vector_objects_equal(proc, second, eagle_remote_decimal(proc, "92")) ||
        eagle_cached_safe_remote_msg(proc, shape, "fillColor", 0, 0, 0, 0) ||
        eagle_cached_safe_remote_msg(proc, baseLayer, "contents", 0, 0, 0, 0)) return false;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        return !eagle_cached_safe_remote_msg(proc, shape, "animationForKey:",
                   eagle_cached_NSString(proc, kEagleSignaturePhaseKey), 0, 0, 0) &&
            !eagle_cached_safe_remote_msg(proc, shape, "animationForKey:",
                   eagle_cached_NSString(proc, kEagleSignatureStrokeKey), 0, 0, 0) &&
            !eagle_main_msg(proc, baseLayer, "animationForKey:",
                   eagle_cached_NSString(proc, kEagleSignatureBodyKey), 0, 0, 0) &&
            eagle_signature_vector_ready(proc);
    }
    return eagle_signature_vector_animation_is(proc, shape,
               kEagleSignaturePhaseKey, "lineDashPhase", false) &&
        eagle_signature_vector_animation_is(proc, shape,
               kEagleSignatureStrokeKey, "strokeColor", true) &&
        eagle_signature_vector_animation_is(proc, baseLayer,
               kEagleSignatureBodyKey, "backgroundColor", true) &&
        eagle_signature_vector_ready(proc);
}

static bool eagle_install_signature_aura_vector(RemoteCall *proc, uint64_t baseLayer,
                                                CGRect bounds, bool startAnimation,
                                                const EagleSignatureVectorPalette *palette) {
    if (!eagle_signature_palette_ready(proc, palette) || !baseLayer ||
        !isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
        fabs(bounds.size.width - 134) > 0.5 || fabs(bounds.size.height - 44) > 0.5) return false;
    uint64_t shape = 0, pattern = 0, phase = 0, stroke = 0, body = 0;
    uint64_t bodyValues = 0, strokeValues = 0;
    bool ownsShape = false, attached = false, result = false;
    @try {
        uint64_t darkGray = palette->colors[EagleSignatureDarkGray];
        uint64_t gray = palette->colors[EagleSignatureGray];
        uint64_t black = palette->colors[EagleSignatureBlack];
        uint64_t white = palette->colors[EagleSignatureWhite];
        uint64_t lightGray = palette->colors[EagleSignatureLightGray];
        if (!darkGray || !gray || !black || !white || !lightGray) return false;
        if (!startAnimation) {
            // A fresh staging layer is required. Replacing an existing visual
            // is the caller's verified transaction, never this helper's job.
            eagle_island_trace("signature.shape", "phase=begin step=preflight selector=sublayers");
            bool layersRead = false;
            uint64_t layers = eagle_main_read(proc, baseLayer, "sublayers", 0, 0, 0, 0, &layersRead);
            uint64_t existingCount = layers ? eagle_cached_safe_remote_msg(proc, layers, "count", 0, 0, 0, 0) : 0;
            if (!layersRead || existingCount != 0) {
                eagle_island_trace("signature.shape", "result=failed step=preflight");
                return false;
            }
            eagle_island_trace("signature.shape", "phase=begin step=create selector=new");
            shape = eagle_cached_safe_remote_msg(
                proc, eagle_cached_class(proc, "CAShapeLayer"), "new", 0, 0, 0, 0);
            ownsShape = shape != 0;
            eagle_island_trace("signature.shape", "phase=end step=create result=%s", shape ? "ready" : "failed");
            if (!shape) return false;
            eagle_island_trace("signature.pattern", "phase=begin step=create selector=initWithCapacity:");
            pattern = eagle_signature_vector_new_array(proc, 2);
            eagle_island_trace("signature.pattern", "phase=end step=create result=%s", pattern ? "ready" : "failed");
            if (!pattern) return false;
            eagle_island_trace("signature.pattern", "phase=begin step=values selector=addObject:");
            uint64_t first = eagle_remote_decimal(proc, "60"), second = eagle_remote_decimal(proc, "92");
            if (!first || !second ||
                !eagle_signature_vector_send(proc, pattern, "addObject:", first) ||
                !eagle_signature_vector_send(proc, pattern, "addObject:", second)) {
                eagle_island_trace("signature.pattern", "result=failed step=values");
                return false;
            }
            eagle_island_trace("signature.pattern", "phase=end step=values result=ready");
            eagle_island_trace("signature.configure", "phase=begin step=shape selector=setFrame:");
            CGRect localBounds = CGRectMake(0, 0, bounds.size.width, bounds.size.height);
            bool configured = eagle_main_set_rect(proc, shape, "setFrame:", localBounds) &&
                eagle_signature_vector_set_path(proc, shape, localBounds) &&
                eagle_signature_vector_send(proc, shape, "setName:",
                    eagle_cached_NSString(proc, kEagleSignatureStrokeName)) &&
                eagle_signature_vector_send(proc, shape, "setFillColor:", 0) &&
                eagle_signature_vector_send(proc, shape, "setStrokeColor:", white) &&
                eagle_signature_vector_send(proc, shape, "setLineCap:", eagle_cached_NSString(proc, "round")) &&
                eagle_signature_vector_send(proc, shape, "setLineDashPattern:", pattern) &&
                eagle_set_remote_decimal_value(proc, shape, "lineWidth", "3") &&
                eagle_set_remote_decimal_value(proc, shape, "lineDashPhase", "0") &&
                !eagle_cached_safe_remote_msg(proc, baseLayer, "contents", 0, 0, 0, 0) &&
                eagle_signature_vector_objects_equal(proc,
                    eagle_cached_safe_remote_msg(proc, baseLayer, "backgroundColor", 0, 0, 0, 0), darkGray) &&
                eagle_signature_vector_objects_equal(proc,
                    eagle_cached_safe_remote_msg(proc, baseLayer, "borderColor", 0, 0, 0, 0), black) &&
                eagle_signature_vector_number_is(proc, baseLayer, "borderWidth", "3");
            eagle_island_trace("signature.configure", "phase=end step=shape result=%s", configured ? "ready" : "failed");
            if (configured) eagle_island_trace("signature.attach", "phase=begin selector=addSublayer:");
            attached = configured && eagle_main_send(proc, baseLayer, "addSublayer:", shape, 0, 0, 0);
            eagle_island_trace("signature.attach", "phase=end selector=addSublayer: result=%s", attached ? "ready" : "failed");
            result = attached && eagle_signature_vector_shape(proc, baseLayer) == shape &&
                eagle_signature_vector_ready(proc);
            return result;
        }
        shape = eagle_signature_vector_shape(proc, baseLayer);
        if (!shape) return false;
        if (UIAccessibilityIsReduceMotionEnabled()) {
            result = eagle_verify_signature_aura_vector(proc, baseLayer, palette);
            return result;
        }
        phase = eagle_signature_vector_new_animation(proc, "CABasicAnimation", "lineDashPhase");
        stroke = eagle_signature_vector_new_animation(proc, "CAKeyframeAnimation", "strokeColor");
        body = eagle_signature_vector_new_animation(proc, "CAKeyframeAnimation", "backgroundColor");
        bodyValues = eagle_signature_vector_new_array(proc, 3);
        strokeValues = eagle_signature_vector_new_array(proc, 3);
        if (!phase || !stroke || !body || !bodyValues || !strokeValues) return false;
        uint64_t backgroundColors[] = {darkGray, gray, darkGray};
        uint64_t strokeColors[] = {white, lightGray, white};
        for (size_t index = 0; index < 3; index++) {
            if (!eagle_signature_vector_send(proc, bodyValues, "addObject:", backgroundColors[index]) ||
                !eagle_signature_vector_send(proc, strokeValues, "addObject:", strokeColors[index])) return false;
        }
        bool configured = eagle_signature_vector_send(proc, phase, "setFromValue:", eagle_remote_decimal(proc, "0")) &&
            eagle_signature_vector_send(proc, phase, "setToValue:", eagle_remote_decimal(proc, "-152")) &&
            eagle_signature_vector_send(proc, stroke, "setValues:", strokeValues) &&
            eagle_signature_vector_send(proc, body, "setValues:", bodyValues) &&
            eagle_signature_vector_send(proc, stroke, "setCalculationMode:", eagle_cached_NSString(proc, "linear")) &&
            eagle_signature_vector_send(proc, body, "setCalculationMode:", eagle_cached_NSString(proc, "linear"));
        bool phaseAdded = configured && eagle_main_send(proc, shape, "addAnimation:forKey:",
            phase, eagle_cached_NSString(proc, kEagleSignaturePhaseKey), 0, 0);
        bool strokeAdded = phaseAdded && eagle_main_send(proc, shape, "addAnimation:forKey:",
            stroke, eagle_cached_NSString(proc, kEagleSignatureStrokeKey), 0, 0);
        bool bodyAdded = strokeAdded && eagle_main_send(proc, baseLayer, "addAnimation:forKey:",
            body, eagle_cached_NSString(proc, kEagleSignatureBodyKey), 0, 0);
        result = bodyAdded && eagle_verify_signature_aura_vector(proc, baseLayer, palette);
        return result;
    } @finally {
        // On an installation failure the root transaction removes its own
        // staging view. Never remove or restyle a previously committed Aura.
        if (!result && ownsShape && attached && eagle_signature_vector_ready(proc)) {
            eagle_main_send(proc, shape, "removeFromSuperlayer", 0, 0, 0, 0);
        }
        eagle_signature_vector_release(proc, pattern);
        eagle_signature_vector_release(proc, bodyValues);
        eagle_signature_vector_release(proc, strokeValues);
        eagle_signature_vector_release(proc, phase);
        eagle_signature_vector_release(proc, stroke);
        eagle_signature_vector_release(proc, body);
        if (ownsShape) eagle_signature_vector_release(proc, shape);
    }
}

#endif
