#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef void (*HttpWake)(void *, uint64_t);
typedef void (*HttpReceive)(void *, uint32_t, int, const void *, size_t);
enum HttpEvent {
    HttpHead, HttpData, HttpEnd, HttpError, HttpDenied,
    SocketOpen, SocketText, SocketBinary, SocketSent, SocketClose, SocketError, SocketQuota, HttpBodyWanted,
    TcpReady, TcpRead, TcpEnd, TcpWritten, TcpFailure
};

const void *nsh_http_setup(void *user, uint64_t *id, int32_t *test_port);
bool nsh_http_granted(const void *, const char *, const char *, const char *, uint16_t, const char *);
bool nsh_tcp_granted(const void *, const char *, uint16_t);
int nsh_tcp_open(void *, uint32_t, const char *, uint16_t);
bool nsh_tcp_io(void *, uint32_t, unsigned, const char *, size_t);
void *nsh_http_create(void *user, HttpWake wake, uint64_t *id);
void nsh_http_destroy(void *);
int nsh_http_start(void *, uint32_t token, const char *json, size_t len, const void *body, size_t size);
void nsh_http_upload(void *, uint32_t token, const void *, size_t, bool done);
bool nsh_socket_send(void *, uint32_t, bool text, const void *, size_t);
void nsh_socket_close(void *, uint32_t, uint16_t, const void *, size_t);
void nsh_http_cancel(void *, uint32_t);
void nsh_http_consumed(void *, uint32_t, size_t);
bool nsh_http_pending(void *);
void nsh_http_drain(void *, HttpReceive, void *);
char *nsh_parse_url(const char *input, const char *base);
