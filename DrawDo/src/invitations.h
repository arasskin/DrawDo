#ifndef ICARE_INVITATIONS_H
#define ICARE_INVITATIONS_H
#include <stdbool.h>
void invitation_received(const char *token);
void invitation_peer(const char *key, const char *name);
void invitation_end(bool ok, const char *link, const char *url);
bool invitation_send(const char *url, const char *body, const char *signature);
void invitation_share(const char *url, bool copy);
#endif
