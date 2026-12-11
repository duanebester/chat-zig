//! ChatZig's Gooey resource budget.
//!
//! Gooey reserves every pool at init from one `ResourceLimits` value and
//! panics, naming the field, when a frame needs more. ChatZig fits the
//! `small` profile, which also carries the four font faces it uses (regular,
//! medium, semibold, bold) and two `TextArea` slots. The transcript is a
//! `List` that builds only the messages in view, and Gooey draws only the
//! glyphs a scroll box shows, so its cost follows the window, not the length
//! of the conversation.

const std = @import("std");
const gooey = @import("gooey");

const state = @import("state.zig");
const jobs = @import("jobs.zig");

pub const limits: gooey.ResourceLimits = blk: {
    var value = gooey.ResourceLimits.small;
    // A job result carries up to `jobs.text_bytes_max` (4 KiB) of text: a
    // streamed piece, an error, or a transcript (2 KiB).
    value.events.job_result_bytes_max = 8 * 1024;
    // Gen UI replies: a whole message of OpenUI, from the gooey-openui README's
    // starting budget, with the source cut to `MAX_MESSAGE_LEN`. Long prose in
    // generated Text needs the frame's text budget raised too.
    value.build.text_bytes_frame_max = @FieldType(gooey.ResourceLimits, "build").ceiling.text_bytes_frame_max;
    value.openui = .{
        .program = .{
            .source_bytes_max = state.MAX_MESSAGE_LEN,
            .token_count_max = 8 * 1024,
            .statement_count_max = 512,
            .node_count_max = 8 * 1024,
            .extra_count_max = 8 * 1024,
            .unresolved_count_max = 256,
        },
        .evaluate = .{
            .value_count_max = 8 * 1024,
            .string_bytes_max = 128 * 1024,
            .step_count_max = 64 * 1024,
            .work_count_max = 4096,
            .stack_count_max = 4096,
            .state_count_max = 64,
            .override_text_bytes_max = 1024,
            .sort_count_max = 1024,
            .loop_depth_max = 16,
        },
        .render = .{
            .box_depth_max = 32,
            .visit_count_max = 1024,
            .stack_count_max = 1024,
            .push_count_max = 8 * 1024,
            .text_bytes_max = 16 * 1024,
        },
        .transcript = .{ .recent_count_max = 1 },
    };
    break :blk value;
};

comptime {
    // The rows in view copy their text into the frame: a full-length message
    // fits, beside the chrome.
    std.debug.assert(state.MAX_MESSAGE_LEN < limits.build.text_bytes_frame_max);
    std.debug.assert(state.MAX_INPUT_LEN <= limits.text.area.bytes_max);
    std.debug.assert(limits.events.job_count_max >= 2);
    std.debug.assert(jobs.ChatJob.posts_max + jobs.TranscribeJob.posts_max <= limits.events.job_result_count_max);
    std.debug.assert(@sizeOf(jobs.ChatJob.Result) <= limits.events.job_result_bytes_max);
    std.debug.assert(@sizeOf(jobs.TranscribeJob.Result) <= limits.events.job_result_bytes_max);
    // One row per message, and one cached size per message text.
    std.debug.assert(state.MAX_MESSAGES <= limits.text.text_size_slot_count_max);
    // `genui.sync` feeds a whole message into one reply without a size check.
    std.debug.assert(limits.openui.?.program.source_bytes_max == state.MAX_MESSAGE_LEN);
}
