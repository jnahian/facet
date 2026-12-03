// crates/prism-ffi
char *prism_start(void (*on_event)(const char *json));
char *prism_invoke(const char *cmd, const char *args_json);
void prism_free(char *s);
void prism_shutdown(void);
