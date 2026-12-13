#include "service.h"
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static size_t collect(char *data, size_t unit, size_t count, void *context) {
  lb_buffer *b = context;
  if (unit && count > SIZE_MAX / unit) return 0;
  size_t size = unit * count;
  if (size > PNS_MAX_BODY - b->size || !lb_append(b, data, size)) return 0;
  return size;
}
static int post(const char *url, const char *content_type, const char *authorization,
                const char *body, lb_buffer *response, long *status) {
  CURL *curl = curl_easy_init(); if (!curl) return 503;
  struct curl_slist *headers = NULL;
  headers = curl_slist_append(headers, content_type);
  if (authorization) headers = curl_slist_append(headers, authorization);
  curl_easy_setopt(curl, CURLOPT_URL, url);
  curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "https");
#ifdef PNS_TESTING
  if (!strncmp(url, "http://127.0.0.1:", 17)) curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "http,https");
#endif
  curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);
  curl_easy_setopt(curl, CURLOPT_POSTFIELDS, body);
  curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 5L);
  curl_easy_setopt(curl, CURLOPT_TIMEOUT, 15L);
  curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
  curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, collect);
  curl_easy_setopt(curl, CURLOPT_WRITEDATA, response);
  CURLcode rc = curl_easy_perform(curl);
  curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, status);
  curl_slist_free_all(headers); curl_easy_cleanup(curl);
  return rc == CURLE_OK ? 0 : 504; // May have reached FCM; don't blindly resend.
}
static char *base64(const void *bytes, size_t size) {
  size_t n = sodium_base64_ENCODED_LEN(size, sodium_base64_VARIANT_URLSAFE_NO_PADDING);
  char *text = malloc(n);
  if (text) sodium_bin2base64(text, n, bytes, size, sodium_base64_VARIANT_URLSAFE_NO_PADDING);
  return text;
}
bool pns_credentials(pns_service *s, const char *file) {
#ifdef PNS_TESTING
  if (getenv("PNS_TEST_FCM_URL") && !getenv("PNS_TEST_OAUTH_URL")) return true;
#endif
  if (!file) return false;
  FILE *f = fopen(file, "rb"); if (!f) return false;
  char buffer[PNS_MAX_BODY + 1]; size_t n = fread(buffer, 1, sizeof(buffer), f);
  bool ok = !ferror(f) && n <= PNS_MAX_BODY; fclose(f);
  if (ok) s->credentials = pns_parse(buffer, n);
  sodium_memzero(buffer, sizeof(buffer));
  const char *project = pns_string(s->credentials, "project_id", 128);
  if (!project || !pns_string(s->credentials, "client_email", 512) || !pns_string(s->credentials, "private_key", 16000)) return false;
  for (const char *p = project; *p; ++p)
    if (!((*p >= 'a' && *p <= 'z') || (*p >= '0' && *p <= '9') || *p == '-')) return false;
  return true;
}
static bool access_token(pns_service *s) {
  if (s->access_token && time(NULL) + 60 < s->token_expires) return true;
  json_object *claims = json_object_new_object();
  json_object_object_add(claims, "iss", json_object_new_string(pns_string(s->credentials, "client_email", 512)));
  json_object_object_add(claims, "scope", json_object_new_string("https://www.googleapis.com/auth/firebase.messaging"));
  json_object_object_add(claims, "aud", json_object_new_string("https://oauth2.googleapis.com/token"));
  json_object_object_add(claims, "iat", json_object_new_int64(time(NULL)));
  json_object_object_add(claims, "exp", json_object_new_int64(time(NULL) + 3600));
  const char *json = json_object_to_json_string_ext(claims, JSON_C_TO_STRING_PLAIN);
  char *payload = base64(json, strlen(json)); json_object_put(claims);
  if (!payload) return false;
  const char *header = "eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9";
  size_t size = strlen(header) + strlen(payload) + 2;
  char *signing = malloc(size); if (!signing) { free(payload); return false; }
  snprintf(signing, size, "%s.%s", header, payload); free(payload);
  const char *private_key = pns_string(s->credentials, "private_key", 16000);
  BIO *bio = BIO_new_mem_buf(private_key, (int)strlen(private_key));
  EVP_PKEY *key = bio ? PEM_read_bio_PrivateKey(bio, NULL, NULL, NULL) : NULL;
  BIO_free(bio);
  EVP_MD_CTX *ctx = EVP_MD_CTX_new(); size_t signature_size = 0;
  bool ok = key && EVP_PKEY_is_a(key, "RSA") && ctx &&
    EVP_DigestSignInit(ctx, NULL, EVP_sha256(), NULL, key) == 1 &&
    EVP_DigestSign(ctx, NULL, &signature_size, (unsigned char *)signing, strlen(signing)) == 1;
  unsigned char *signature = ok ? malloc(signature_size) : NULL;
  ok = signature && EVP_DigestSign(ctx, signature, &signature_size, (unsigned char *)signing, strlen(signing)) == 1;
  EVP_MD_CTX_free(ctx); EVP_PKEY_free(key);
  char *sig = ok ? base64(signature, signature_size) : NULL; free(signature);
  if (!sig) { free(signing); return false; }
  const char *grant = "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=";
  size = strlen(grant) + strlen(signing) + strlen(sig) + 2;
  char *form = malloc(size);
  if (form) snprintf(form, size, "%s%s.%s", grant, signing, sig);
  free(signing); free(sig);
  if (!form) return false;
  lb_buffer response = {0}; long status = 0;
  const char *oauth_url = "https://oauth2.googleapis.com/token";
#ifdef PNS_TESTING
  if (getenv("PNS_TEST_OAUTH_URL")) oauth_url = getenv("PNS_TEST_OAUTH_URL");
#endif
  int rc = post(oauth_url, "Content-Type: application/x-www-form-urlencoded", NULL, form, &response, &status);
  sodium_memzero(form, strlen(form)); free(form);
  json_object *result = !rc && status == 200 ? pns_parse((const char *)response.data, response.size) : NULL;
  const char *token = pns_string(result, "access_token", 8192); json_object *expires = NULL;
  ok = token && json_object_object_get_ex(result, "expires_in", &expires) &&
    json_object_is_type(expires, json_type_int) && json_object_get_int(expires) > 60 && json_object_get_int(expires) <= 86400;
  if (ok) {
    free(s->access_token); s->access_token = strdup(token);
    s->token_expires = time(NULL) + json_object_get_int(expires);
    ok = s->access_token != NULL;
  }
  json_object_put(result); lb_buffer_free(&response); return ok;
}
int pns_fcm(pns_service *s, const char *token, json_object *message) {
  char url[512], authorization[8300];
#ifdef PNS_TESTING
  const char *test_url = getenv("PNS_TEST_FCM_URL");
  if (test_url) {
    snprintf(url, sizeof(url), "%s", test_url);
    if (getenv("PNS_TEST_OAUTH_URL")) {
      if (!access_token(s)) return 503;
      snprintf(authorization, sizeof(authorization), "Authorization: Bearer %s", s->access_token);
    } else strcpy(authorization, "Authorization: Bearer test");
  }
  else
#endif
  {
    if (!access_token(s)) return 503; // No message send attempted yet.
    snprintf(url, sizeof(url), "https://fcm.googleapis.com/v1/projects/%s/messages:send", pns_string(s->credentials, "project_id", 128));
    snprintf(authorization, sizeof(authorization), "Authorization: Bearer %s", s->access_token);
  }
  json_object_object_add(message, "fid", json_object_new_string(token));
  json_object *request = json_object_new_object();
  json_object_object_add(request, "message", json_object_get(message));
  lb_buffer response = {0}; long status = 0;
  int rc = post(url, "Content-Type: application/json", authorization,
                json_object_to_json_string_ext(request, JSON_C_TO_STRING_PLAIN), &response, &status);
  json_object_put(request);
  int result = rc;
  if (!rc) {
    if (status == 200) result = 0;
    else if (status == 429) result = 429;
    else if (status == 401) { s->token_expires = 0; result = 503; }
    else if (status >= 500) result = 503;
    else if (status == 404) result = 410;
    else result = 502;
  }
  // Do not log provider bodies: they can contain private device tokens.
  lb_buffer_free(&response); return result;
}
