package i18n

import (
	"bytes"
	"fmt"
	"sync"
	"testing"

	"github.com/chai2010/gettext-go"
	"github.com/chai2010/gettext-go/po"
)

// The original ZIP held only the selected locale's two message files.
// In particular gettext must not see the host locale when it first
// initializes, before LoadTranslations sets the requested language.
func TestEmbeddedCatalog(t *testing.T) {
	for root, langs := range knownTranslations {
		for _, lang := range langs {
			t.Run(root+"/"+lang, func(t *testing.T) {
				var catalog gettext.FileSystem = embeddedCatalog{root, lang}
				if got := catalog.LocaleList(); len(got) != 1 || got[0] != lang {
					t.Fatalf("unexpected locales %v", got)
				}
				for _, ext := range []string{".po", ".mo"} {
					path := "translations/" + root + "/" + lang + "/LC_MESSAGES/k8s" + ext
					want, err := translations.ReadFile(path)
					if err != nil {
						t.Fatal(err)
					}
					got, err := catalog.LoadMessagesFile("k8s", lang, ext)
					if err != nil || !bytes.Equal(got, want) {
						t.Fatalf("incorrect contents of %s, error %v", path, err)
					}
				}
				other := "default"
				if lang == other {
					other = "en_US"
				}
				for _, args := range [][3]string{{"k8s", other, ".po"}, {"other", lang, ".mo"}, {"k8s", lang, ".json"}} {
					if _, err := catalog.LoadMessagesFile(args[0], args[1], args[2]); err == nil {
						t.Fatalf("unexpected message file %v", args)
					}
				}
				if _, err := catalog.LoadResourceFile("k8s", lang, "k8s.po"); err == nil {
					t.Fatal("unexpected resource")
				}
			})
		}
	}
}

func TestEnglishIdentity(t *testing.T) {
	for _, lang := range []string{"default", "en_US"} {
		t.Run(lang, func(t *testing.T) {
			c := embeddedCatalog{"kubectl", lang}
			data, err := translations.ReadFile(c.path(".po"))
			if err != nil {
				t.Fatal(err)
			}
			messages, err := po.Load(data)
			if err != nil {
				t.Fatal(err)
			}
			if len(messages.Messages) == 0 {
				t.Fatal("empty catalog")
			}
			if err := LoadTranslations("kubectl", func() string { return lang }); err != nil {
				t.Fatal(err)
			}
			if bindEnglish == nil {
				t.Fatal("English catalog was not deferred")
			}
			for _, m := range messages.Messages {
				if m.MsgContext != "" || m.MsgIdPlural != "" || len(m.MsgStrPlural) != 0 || m.MsgId != m.MsgStr || T(m.MsgId) != m.MsgStr {
					t.Fatalf("review English shortcut for %q", m.MsgId)
				}
			}
			// The first plural request must consult gettext even for English.
			// Known singular-only keys and unknown keys have different fallbacks.
			ref := gettext.New("k8s", "kubectl.zip", c).SetLanguage(lang)
			var wg sync.WaitGroup
			for _, key := range []string{messages.Messages[0].MsgId, "missing %d"} {
				for _, n := range []int{1, 2, 3} {
					want := fmt.Sprintf(ref.PNGettext("", key, key+".plural", n), n)
					wg.Go(func() {
						if got := T(key, n); got != want {
							t.Errorf("%s plural %d: got %q, want %q", lang, n, got, want)
						}
					})
				}
			}
			wg.Wait()
		})
	}
}

func BenchmarkLoadTranslations(b *testing.B) {
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		if err := LoadTranslations("kubectl", func() string { return "default" }); err != nil {
			b.Fatal(err)
		}
		T("Print the list of flags inherited by all commands")
	}
}
