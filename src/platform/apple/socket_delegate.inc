// Inside MiniTransport. The session delegate, receive and send completions
// can race each other and VM teardown. Only the first terminal event wins.
- (void)finishSocket:(MiniSocket *)socket code:(NSInteger)code reason:(NSData *)reason error:(NSError *)error {
    if (!socket || _active[socket.token] != socket) return;
    if (code == 0 || code == 1006) {
        NSString *message = error.localizedDescription ?: @"WebSocket closed without a close frame";
        NSString *name = error.code == NSURLErrorTimedOut ? @"ETIMEDOUT" : socket.opened ? @"ERR_SOCKET_CLOSED" : @"EPROTO";
        [self enqueue:socket kind:SocketError data:[NSJSONSerialization dataWithJSONObject:
            @{@"code":name, @"message":message} options:0 error:NULL]];
    } else {
        NSString *text = reason ? [[NSString alloc] initWithData:reason encoding:NSUTF8StringEncoding] : nil;
        [self enqueue:socket kind:SocketClose data:[NSJSONSerialization dataWithJSONObject:
            @{@"code":@(code), @"reason":text ?: @""} options:0 error:NULL]];
    }
}

- (void)readSocket:(MiniSocket *)socket {
    if (socket.receiving || socket.closing || socket.messages >= socket.maxMessages ||
        socket.unread >= socketLimit || _active[socket.token] != socket) return;
    socket.receiving = YES;
    NSURLSessionWebSocketTask *ws = (NSURLSessionWebSocketTask *)socket.task;
    __weak MiniTransport *weakBank = self;
    __weak MiniSocket *weakSocket = socket;
    [ws receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
        MiniTransport *bank = weakBank;
        MiniSocket *stream = weakSocket;
        @synchronized (bank) {
            if (!bank || !stream || bank.active[stream.token] != stream) return;
            stream.receiving = NO;
            // didClose/didComplete owns terminal events, including receive
            // cancellation when the peer completes a normal close handshake.
            if (!message || error) return;
            BOOL text = message.type == NSURLSessionWebSocketMessageTypeString;
            NSData *payload = text ? [message.string dataUsingEncoding:NSUTF8StringEncoding] : message.data;
            stream.unread += payload.length;
            stream.messages++;
            [bank enqueue:stream kind:text ? SocketText : SocketBinary data:payload];
            [bank readSocket:stream];
        }
    }];
}

- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task
    didOpenWithProtocol:(NSString *)protocol {
    @synchronized (self) {
        MiniSocket *socket = (MiniSocket *)_active[@(task.taskDescription.intValue)];
        if (!socket || socket.closing) return;
        socket.opened = YES;
        [self enqueue:socket kind:SocketOpen data:[protocol dataUsingEncoding:NSUTF8StringEncoding]];
        [self readSocket:socket];
    }
}

- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task
    didCloseWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason {
    @synchronized (self) {
        MiniSocket *socket = (MiniSocket *)_active[@(task.taskDescription.intValue)];
        [self finishSocket:socket code:code reason:reason error:nil];
    }
}
