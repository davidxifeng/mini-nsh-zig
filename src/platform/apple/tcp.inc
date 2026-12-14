// Client-only TCP. All connections in a VM share a serial queue and the
// transport event batch. No Network.framework callback ever touches JS.
@interface MiniTCP : MiniExchange
@property nw_connection_t connection;
@property dispatch_source_t timer;
@property NSTimeInterval connecting, reading, writing;
- (void)stop;
- (void)arm;
@end

@implementation MiniTCP
- (void)stop {
    if (_timer) dispatch_source_cancel(_timer);
    _timer = nil;
    if (_connection) nw_connection_cancel(_connection);
    _connection = nil;
}
- (void)arm {
    NSTimeInterval due = _connecting ?: _reading;
    if (_writing && (!due || _writing < due)) due = _writing;
    dispatch_time_t when = due ? dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(MAX(0, due - NSProcessInfo.processInfo.systemUptime) * NSEC_PER_SEC)) : DISPATCH_TIME_FOREVER;
    dispatch_source_set_timer(_timer, when, DISPATCH_TIME_FOREVER, NSEC_PER_MSEC * 10);
}
@end

static NSString *tcp_error(nw_error_t e) {
    if (!e) return @"EIO";
    if (nw_error_get_error_domain(e) == nw_error_domain_dns) return @"ENOTFOUND";
    switch (nw_error_get_error_code(e)) {
        case ECONNREFUSED: return @"ECONNREFUSED";
        case ECONNRESET: return @"ECONNRESET";
        case ENETUNREACH: return @"ENETUNREACH";
        case EHOSTUNREACH: return @"EHOSTUNREACH";
        case ETIMEDOUT: return @"ETIMEDOUT";
        case EPIPE: return @"EPIPE";
        default: return @"EIO";
    }
}

// Caller holds the bank lock. A stale completion cannot match a new owner.
static bool tcp_active(MiniTransport *bank, MiniTCP *socket) {
    return socket && bank.user && bank.tcp[socket.token] == socket;
}
static void tcp_fail(MiniTransport *bank, MiniTCP *socket, NSString *code) {
    [bank enqueue:socket kind:TcpFailure data:[code dataUsingEncoding:NSUTF8StringEncoding]];
    [bank.tcp removeObjectForKey:socket.token];
    [socket stop];
}

int nsh_tcp_open(void *ptr, uint32_t token, const char *host, uint16_t port) {
    @autoreleasepool {
        MiniTransport *bank = (__bridge MiniTransport *)ptr;
        @synchronized (bank) {
            if (!bank.user || !nsh_tcp_granted(bank.rules, host, port)) return HttpDenied;
            if (bank.testPort >= 0 && (bank.testPort != port || strcmp(host, "127.0.0.1"))) return HttpDenied;
            if (bank.tcp.count >= 32 || bank.tcp[@(token)]) return SocketQuota;
            if (!bank.tcp) {
                bank.tcp = [NSMutableDictionary new];
                bank.tcpQueue = dispatch_queue_create("mini-nsh.tcp", dispatch_queue_attr_make_with_autorelease_frequency(
                    DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM));
            }
            NSString *name = [NSString stringWithUTF8String:host];
            if ([name hasPrefix:@"["] && [name hasSuffix:@"]"])
                name = [name substringWithRange:NSMakeRange(1, name.length - 2)];
            nw_endpoint_t endpoint = nw_endpoint_create_host(name.UTF8String, @(port).stringValue.UTF8String);
            if (!endpoint) return HttpError;
            nw_parameters_t config = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,
                                                                      NW_PARAMETERS_DEFAULT_CONFIGURATION);
            MiniTCP *socket = [MiniTCP new];
            socket.connection = nw_connection_create(endpoint, config);
            if (!socket.connection) return HttpError;
            socket.token = @(token);
            bank.tcp[socket.token] = socket;
            __weak MiniTCP *weakSocket = socket;
            __weak MiniTransport *weakBank = bank;
            socket.timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, bank.tcpQueue);
            dispatch_source_set_event_handler(socket.timer, ^{
                MiniTransport *owner = weakBank;
                MiniTCP *s = weakSocket;
                @synchronized (owner) {
                    if (!tcp_active(owner, s)) return;
                    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
                    if ((s.connecting && s.connecting <= now) || (s.reading && s.reading <= now) ||
                        (s.writing && s.writing <= now)) tcp_fail(owner, s, @"ETIMEDOUT");
                    else [s arm];
                }
            });
            socket.connecting = NSProcessInfo.processInfo.systemUptime + 30;
            [socket arm];
            dispatch_activate(socket.timer);
            nw_connection_set_queue(socket.connection, bank.tcpQueue);
            nw_connection_set_state_changed_handler(socket.connection, ^(nw_connection_state_t state, nw_error_t e) {
                MiniTransport *owner = weakBank;
                MiniTCP *s = weakSocket;
                @synchronized (owner) {
                    if (!tcp_active(owner, s)) return;
                    if (state == nw_connection_state_ready && s.connecting) {
                        s.connecting = 0;
                        [s arm];
                        [owner enqueue:s kind:TcpReady data:nil];
                    } else if (state == nw_connection_state_failed || (state == nw_connection_state_waiting && e)) {
                        tcp_fail(owner, s, tcp_error(e));
                    }
                }
            });
            nw_connection_start(socket.connection);
            return 0;
        }
    }
}

bool nsh_tcp_io(void *ptr, uint32_t token, unsigned op, const char *data, size_t len) {
    @autoreleasepool {
        MiniTransport *bank = (__bridge MiniTransport *)ptr;
        @synchronized (bank) {
            MiniTCP *socket = bank.tcp[@(token)];
            if (!socket) return false;
            if (op == 3) {
                [bank.tcp removeObjectForKey:socket.token];
                [socket stop];
                return true;
            }
            if (socket.connecting || len > 1024 * 1024) return false;
            __weak MiniTransport *weakBank = bank;
            __weak MiniTCP *weakSocket = socket;
            NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 30;
            if (op == 1 && !socket.reading && len) {
                socket.reading = deadline;
                [socket arm];
                nw_connection_receive(socket.connection, 1, (uint32_t)len, ^(dispatch_data_t content,
                    nw_content_context_t context, bool done, nw_error_t e) {
                    MiniTransport *owner = weakBank;
                    MiniTCP *s = weakSocket;
                    @synchronized (owner) {
                        if (!tcp_active(owner, s)) return;
                        s.reading = 0;
                        [s arm];
                        if (content && dispatch_data_get_size(content))
                            [owner enqueue:s kind:TcpRead data:(NSData *)content];
                        if (e) tcp_fail(owner, s, tcp_error(e));
                        else if (done) [owner enqueue:s kind:TcpEnd data:nil];
                    }
                });
            } else if (op == 2 && !socket.writing && data) {
                socket.writing = deadline;
                [socket arm];
                dispatch_data_t bytes = dispatch_data_create(data, len, bank.tcpQueue, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
                nw_connection_send(socket.connection, bytes, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t e) {
                    MiniTransport *owner = weakBank;
                    MiniTCP *s = weakSocket;
                    @synchronized (owner) {
                        if (!tcp_active(owner, s)) return;
                        s.writing = 0;
                        [s arm];
                        if (e) tcp_fail(owner, s, tcp_error(e));
                        else [owner enqueue:s kind:TcpWritten data:nil];
                    }
                });
            } else return false;
            return true;
        }
    }
}
