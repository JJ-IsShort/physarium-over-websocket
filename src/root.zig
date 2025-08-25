const std = @import("std");
const tracy = @import("tracy");
const websocket = @import("websocket");

var server: websocket.Server(Handler) = undefined;
var server_thread: std.Thread = undefined;

pub fn start_cli(allocator: std.mem.Allocator, parameters: anytype) !void {
    server = try websocket.Server(Handler).init(allocator, .{
        .port = 9224,
        .address = "0.0.0.0",
        .handshake = .{
            .timeout = 3,
            .max_size = 1024,
            // since we aren't using hanshake.headers
            // we can set this to 0 to save a few bytes.
            .max_headers = 0,
        },
    });

    server_thread = try std.Thread.spawn(.{ .allocator = allocator }, call_server, .{parameters});
}

pub fn end_cli() !void {
    server.stop();
    server.deinit();
    server_thread.join();
}

fn call_server(parameters: *@TypeOf(simulation_parameters)) !void {
    tracy.setThreadName("Websocket");
    defer tracy.message("Graceful websocket thread exit", .{});
    var app = App{ .params = parameters };
    try server.listen(&app);
}

pub const Handler = struct {
    app: *App,
    conn: *websocket.Conn,

    // You must define a public init function which takes
    pub fn init(h: *websocket.Handshake, conn: *websocket.Conn, app: *App) !Handler {
        // `h` contains the initial websocket "handshake" request
        // It can be used to apply application-specific logic to verify / allow
        // the connection (e.g. valid url, query string parameters, or headers)

        _ = h; // we're not using this in our simple case

        return .{
            .app = app,
            .conn = conn,
        };
    }

    pub fn afterInit(handler: *Handler) !void {
        var gpa = std.heap.GeneralPurposeAllocator(.{}){};
        const allocator = gpa.allocator();
        defer _ = gpa.deinit();

        var wb = handler.conn.writeBuffer(allocator, .text);
        defer wb.deinit();
        _ = try wb.interface.write("Success: ");
        try wb.interface.print("{any}", .{simulation_parameters});
        _ = try wb.interface.write("\n");
        try wb.send();
    }

    // You must defined a public clientMessage method
    pub fn clientMessage(self: *Handler, allocator: std.mem.Allocator, data: []const u8) !void {
        const pass_zone = tracy.beginZone(@src(), .{ .name = "Remote command response" });
        defer pass_zone.end();
        const subcommands = enum {
            sample_dist, //
            sample_angle,
            turn_rate,
            move_dist,
            density_scale,
            pheromone_decay_rate,
        };
        var command_iter = std.mem.splitSequence(u8, data, " ");
        const typed_message = std.meta.stringToEnum(subcommands, command_iter.first()) orelse {
            var wb = self.conn.writeBuffer(allocator, .text);
            defer wb.deinit();
            _ = try wb.interface.write("Invalid variable name. Possible names are:\n");
            inline for (@typeInfo(subcommands).@"enum".fields) |value| {
                try wb.interface.print("{s}, ", .{value.name});
            }
            _ = try wb.interface.write("\n");
            try wb.send();
            return;
        };
        _ = command_iter.peek() orelse {
            try self.conn.write("No value provided\n");
            return;
        };
        const arg_1 = command_iter.next().?;
        // const remove_last: u32 = ( //
        //     switch (command_iter.peek() == null) {
        //         true => 1,
        //         false => 0,
        //     });
        const new_value: union(enum) { float: f32, int: u32 } = (switch (typed_message) {
            .sample_dist, .sample_angle, .turn_rate, .move_dist, .pheromone_decay_rate => .{
                .float = std.fmt.parseFloat(f32, arg_1) catch {
                    var wb = self.conn.writeBuffer(allocator, .text);
                    defer wb.deinit();
                    _ = try wb.interface.write("Failed to parse new float value \n");
                    try wb.interface.print("{s}", .{arg_1});
                    _ = try wb.interface.write("\n");
                    try wb.send();
                    return;
                },
            },
            .density_scale => .{
                .int = std.fmt.parseInt(u32, arg_1, 10) catch {
                    var wb = self.conn.writeBuffer(allocator, .text);
                    defer wb.deinit();
                    _ = try wb.interface.write("Failed to parse new int value \n");
                    try wb.interface.print("{s}", .{arg_1});
                    _ = try wb.interface.write("\n");
                    try wb.send();
                    return;
                },
            },
        });
        params_mutex.lock();
        switch (typed_message) {
            .sample_dist => {
                if (command_iter.peek() != null) {
                    const arg_2 = command_iter.next().?;
                    if (std.mem.eql(u8, "mod", arg_2)) {
                        self.app.params.sample_dist_mod = new_value.float;
                    } else if (std.mem.eql(u8, "base", arg_2)) {
                        self.app.params.sample_dist = new_value.float;
                    } else {
                        try self.conn.write("Invalid final argument. Must be mod or base.\n");
                    }
                } else {
                    self.app.params.sample_dist = new_value.float;
                }
            },
            .sample_angle => {
                if (command_iter.peek() != null) {
                    const arg_2 = command_iter.next().?;
                    if (std.mem.eql(u8, "mod", arg_2)) {
                        self.app.params.sample_angle_mod = std.math.pi * new_value.float;
                    } else if (std.mem.eql(u8, "base", arg_2)) {
                        self.app.params.sample_angle = std.math.pi * new_value.float;
                    } else {
                        try self.conn.write("Invalid final argument. Must be mod or base.\n");
                    }
                } else {
                    self.app.params.sample_angle = std.math.pi * new_value.float;
                }
            },
            .turn_rate => {
                if (command_iter.peek() != null) {
                    const arg_2 = command_iter.next().?;
                    if (std.mem.eql(u8, "mod", arg_2)) {
                        self.app.params.turn_rate_mod = std.math.pi * new_value.float;
                    } else if (std.mem.eql(u8, "base", arg_2)) {
                        self.app.params.turn_rate = std.math.pi * new_value.float;
                    } else {
                        try self.conn.write("Invalid final argument. Must be mod or base.\n");
                    }
                } else {
                    self.app.params.turn_rate = std.math.pi * new_value.float;
                }
            },
            .move_dist => {
                if (command_iter.peek() != null) {
                    const arg_2 = command_iter.next().?;
                    if (std.mem.eql(u8, "mod", arg_2)) {
                        self.app.params.move_dist_mod = new_value.float;
                    } else if (std.mem.eql(u8, "base", arg_2)) {
                        self.app.params.move_dist = new_value.float;
                    } else {
                        try self.conn.write("Invalid final argument. Must be mod or base.\n");
                    }
                } else {
                    self.app.params.move_dist = new_value.float;
                }
            },
            .density_scale => {
                self.app.params.density_scale = new_value.int;
            },
            .pheromone_decay_rate => {
                self.app.params.pheromone_decay_rate = new_value.float;
            },
        }
        params_mutex.unlock();
        var wb = self.conn.writeBuffer(allocator, .text);
        defer wb.deinit();
        _ = try wb.interface.write("Success: ");
        try wb.interface.print("{any}", .{simulation_parameters});
        _ = try wb.interface.write("\n");
        try wb.send();
    }
};

pub var params_mutex: std.Thread.Mutex = std.Thread.Mutex{};
pub var simulation_parameters: struct {
    sample_dist: f32 = 0.05,
    sample_angle: f32 = 3.1415 / 4.0,
    turn_rate: f32 = 3.1415 * 2.0,
    move_dist: f32 = 0.085,
    sample_dist_mod: f32 = 0,
    sample_angle_mod: f32 = 0,
    turn_rate_mod: f32 = 0,
    move_dist_mod: f32 = 0,

    density_scale: u32 = 4,
    pheromone_decay_rate: f32 = -1,
} = .{};

const App = struct {
    params: *@TypeOf(simulation_parameters),
};
