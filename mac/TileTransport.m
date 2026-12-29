#import "TileTransport.h"
#import <curl/curl.h>

static size_t appendTile(char *bytes, size_t size, size_t count, void *context) {
    NSMutableData *data = (__bridge NSMutableData *)context;
    size_t length = size * count;
    if (length > 2 * 1024 * 1024 - data.length) return 0;
    [data appendBytes:bytes length:length];
    return length;
}

// Limit this transport to public, unauthenticated map imagery. No redirects.
NSData *FlightLogTile(NSURL *url) {
    if (![url.scheme isEqualToString:@"https"] ||
        ![@[@"server.arcgisonline.com", @"services.arcgisonline.com"] containsObject:url.host]) return nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ curl_global_init(CURL_GLOBAL_DEFAULT); });
    CURL *request = curl_easy_init();
    if (!request) return nil;
    NSMutableData *data = [NSMutableData data];
    curl_easy_setopt(request, CURLOPT_URL, url.absoluteString.UTF8String);
    curl_easy_setopt(request, CURLOPT_HTTP_VERSION, CURL_HTTP_VERSION_1_1);
    curl_easy_setopt(request, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(request, CURLOPT_CONNECTTIMEOUT, 8L);
    curl_easy_setopt(request, CURLOPT_TIMEOUT, 14L);
    curl_easy_setopt(request, CURLOPT_WRITEFUNCTION, appendTile);
    curl_easy_setopt(request, CURLOPT_WRITEDATA, (__bridge void *)data);
    CURLcode result = curl_easy_perform(request);
    long status = 0;
    curl_easy_getinfo(request, CURLINFO_RESPONSE_CODE, &status);
    curl_easy_cleanup(request);
    return result == CURLE_OK && status == 200 ? data : nil;
}
