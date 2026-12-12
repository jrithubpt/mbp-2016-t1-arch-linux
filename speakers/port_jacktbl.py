import sys
p = sys.argv[1]
s = open(p).read()
def rep(old, new):
    global s
    assert s.count(old) == 1, ("not unique/missing", old[:80])
    s = s.replace(old, new)

# 1. lookup by nid
rep("""        struct hda_jack_tbl *jack = codec->jacktbl.list;
        int i;

        if (!nid || !jack)
                return NULL;
        for (i = 0; i < codec->jacktbl.used; i++, jack++)
                if (jack->nid == nid)
                        return jack;
        return NULL;""",
"""#ifdef HDA_JACKTBL_LIST
        struct hda_jack_tbl *jack;

        if (!nid)
                return NULL;
        for (jack = codec->jacktbl; jack; jack = jack->next)
                if (jack->nid == nid)
                        return jack;
        return NULL;
#else
        struct hda_jack_tbl *jack = codec->jacktbl.list;
        int i;

        if (!nid || !jack)
                return NULL;
        for (i = 0; i < codec->jacktbl.used; i++, jack++)
                if (jack->nid == nid)
                        return jack;
        return NULL;
#endif""")

# 2. allocation (mirrors snd_hda_jack_tbl_new in kernel 7.3 sound/hda/common/jack.c)
rep("""        jack = snd_array_new(&codec->jacktbl);
        if (!jack)
                return NULL;""",
"""#ifdef HDA_JACKTBL_LIST
        jack = kzalloc(sizeof(*jack), GFP_KERNEL);
        if (!jack)
                return NULL;
        if (!codec->jacktbl)
                codec->jacktbl = jack;
        else
                codec->jacktbl_last->next = jack;
        codec->jacktbl_last = jack;
        codec->jacktbl_used++;
#else
        jack = snd_array_new(&codec->jacktbl);
        if (!jack)
                return NULL;
#endif""")
rep("""                jack->tag = codec->jacktbl.used;""",
"""#ifdef HDA_JACKTBL_LIST
                jack->tag = codec->jacktbl_used;
#else
                jack->tag = codec->jacktbl.used;
#endif""")

# 3. debug dump
rep("""        struct hda_jack_tbl *jack = codec->jacktbl.list;
        int i;
        struct hda_jack_callback *cb;

        for (i = 0; i < codec->jacktbl.used; i++, jack++) {""",
"""        struct hda_jack_tbl *jack;
        int i = 0;
        struct hda_jack_callback *cb;

#ifdef HDA_JACKTBL_LIST
        for (jack = codec->jacktbl; jack; jack = jack->next, i++) {
#else
        for (jack = codec->jacktbl.list; i < codec->jacktbl.used; i++, jack++) {
#endif""")
open(p, "w").write(s)
print("ported", p)
