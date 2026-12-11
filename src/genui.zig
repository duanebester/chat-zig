//! Gen UI for assistant replies: each reply is an OpenUI Lang program that
//! gooey-openui parses, evaluates, and draws as native UI.
//!
//! A `Reply` holds about 2 MiB of parse and evaluation state, too much for one
//! per message. `Pool` lends `slot_count` of them to the assistant rows in view,
//! keyed by message `seq`. Each frame a row syncs its slot from the message
//! text, which only grows while it streams: new bytes are fed, and a finished
//! message is finished. A row that scrolls back into view rebuilds from its text,
//! so `@Set` state is lost when its slot is lent to another row.
//!
//! Rows draw in frame order, and a slot's image keys and button actions are read
//! after the walk, so a slot used this frame is never lent again in the same
//! frame. A row that finds every slot busy draws its text plainly; with a 700 px
//! window that needs more than `slot_count` replies in view at once.
const std = @import("std");
const gooey = @import("gooey");
const openui = @import("gooey-openui");

const limits_mod = @import("limits.zig");

const assert = std.debug.assert;

pub const genui_limits = limits_mod.limits.openui.?;
pub const Reply = openui.Reply(genui_limits);
pub const slot_count: u32 = 6;

/// The system prompt: upstream's text for the standard catalog.
pub const system_prompt = openui.prompt(&openui.render.components, openui.render.root_component);

const evaluate_options: openui.evaluate.Options = .{
    .specs = openui.render.specs,
    .functions = &.{},
    .actions = &.{},
};

pub const Pool = struct {
    replies: [slot_count]Reply,
    /// The message each slot holds, by `seq`; null while free.
    seqs: [slot_count]?u64,
    /// The frame (its `cx.now()`) that last drew each slot, for eviction.
    used_ns: [slot_count]u64,

    /// Large: initialized in place, inside the heap-allocated app state.
    pub noinline fn initInPlace(self: *Pool) void {
        for (&self.replies) |*reply| reply.initInPlace(evaluate_options);
        @memset(&self.seqs, null);
        @memset(&self.used_ns, 0);
        assert(self.seqs[0] == null);
        assert(self.replies[slot_count - 1].text().len == 0);
    }

    /// Frees every slot, for a cleared or restored conversation.
    pub fn forget(self: *Pool) void {
        @memset(&self.seqs, null);
        @memset(&self.used_ns, 0);
        assert(self.find(0) == null);
    }

    /// The slot for message `seq`, synced to `text`, or null when every slot
    /// drew this frame. `complete` is false while the message still streams.
    pub fn acquire(self: *Pool, options: struct {
        seq: u64,
        text: []const u8,
        complete: bool,
        now_ns: u64,
    }) ?u32 {
        assert(options.text.len <= genui_limits.program.source_bytes_max);
        const slot = self.find(options.seq) orelse self.evict(options.seq, options.now_ns) orelse
            return null;
        assert(slot < slot_count);
        self.used_ns[slot] = options.now_ns;
        sync(&self.replies[slot], options.text, options.complete);
        return slot;
    }

    fn find(self: *const Pool, seq: u64) ?u32 {
        for (self.seqs, 0..) |held, slot| {
            if (held == seq) return @intCast(slot);
        }
        return null;
    }

    /// The least recently drawn slot not drawn this frame, reset for `seq`.
    fn evict(self: *Pool, seq: u64, now_ns: u64) ?u32 {
        var best: ?u32 = null;
        var slot: u32 = 0;
        while (slot < slot_count) : (slot += 1) {
            if (self.seqs[slot] != null and self.used_ns[slot] == now_ns) continue;
            if (best == null or self.used_ns[slot] < self.used_ns[best.?]) best = slot;
        }
        const chosen = best orelse return null;
        self.replies[chosen].reset();
        self.seqs[chosen] = seq;
        assert(self.replies[chosen].text().len == 0);
        return chosen;
    }
};

/// Feeds the bytes `text` has past what the reply holds, and finishes it once
/// the message is complete. A message only grows, so the reply's text is
/// always a prefix of it.
fn sync(reply: *Reply, text: []const u8, complete: bool) void {
    const held = reply.text().len;
    assert(held <= text.len);
    assert(std.mem.eql(u8, reply.text(), text[0..held]));
    if (held < text.len) {
        // The budget's source limit equals the message limit, so the text fits.
        reply.feed(text[held..]) catch unreachable;
    }
    if (complete and !reply.status().finished) reply.finish();
}

/// A reply draws as UI once it built a root; otherwise, such as a plain-text
/// reply from an older session, the row shows its text.
pub fn drawsUI(reply: *Reply) bool {
    reply.update();
    const status = reply.status();
    if (status.build_error != null) return false;
    return reply.result.root.tag == .component;
}
