// Spike token server: a JWKS, GET /token?user=u1 and POST /upload.
// The RSA key is new at each start. Local spike use only.
package main

import (
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"log"
	"math/big"
	"net/http"
	"os"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

var b64 = base64.RawURLEncoding

type op struct {
	Op    string            `json:"op"`
	Table string            `json:"table"`
	ID    string            `json:"id"`
	Data  map[string]string `json:"data"`
}

func main() {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		log.Fatal(err)
	}
	pool, err := pgxpool.New(context.Background(), os.Getenv("DATABASE_URL"))
	if err != nil {
		log.Fatal(err)
	}
	jwks, _ := json.Marshal(map[string]any{"keys": []map[string]string{{
		"kty": "RSA", "alg": "RS256", "use": "sig", "kid": "spike",
		"n": b64.EncodeToString(key.N.Bytes()), "e": b64.EncodeToString(big.NewInt(int64(key.E)).Bytes()),
	}}})

	mux := http.NewServeMux()
	mux.HandleFunc("GET /jwks.json", func(w http.ResponseWriter, r *http.Request) { w.Write(jwks) })
	mux.HandleFunc("GET /token", func(w http.ResponseWriter, r *http.Request) {
		now := time.Now().Unix()
		head, _ := json.Marshal(map[string]string{"alg": "RS256", "typ": "JWT", "kid": "spike"})
		body, _ := json.Marshal(map[string]any{"sub": r.URL.Query().Get("user"), "aud": "spike", "iat": now, "exp": now + 3600})
		unsigned := b64.EncodeToString(head) + "." + b64.EncodeToString(body)
		sum := sha256.Sum256([]byte(unsigned))
		sig, _ := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, sum[:])
		json.NewEncoder(w).Encode(map[string]string{"token": unsigned + "." + b64.EncodeToString(sig)})
	})
	mux.HandleFunc("POST /upload", func(w http.ResponseWriter, r *http.Request) {
		var ops []op
		if err := json.NewDecoder(r.Body).Decode(&ops); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		for _, o := range ops {
			var err error
			switch o.Op {
			case "PUT":
				_, err = pool.Exec(r.Context(), `INSERT INTO items (id, user_id, title) VALUES ($1, $2, $3)
					ON CONFLICT (id) DO UPDATE SET user_id = $2, title = $3`, o.ID, o.Data["user_id"], o.Data["title"])
			case "PATCH":
				_, err = pool.Exec(r.Context(), `UPDATE items SET title = $2 WHERE id = $1`, o.ID, o.Data["title"])
			case "DELETE":
				_, err = pool.Exec(r.Context(), `DELETE FROM items WHERE id = $1`, o.ID)
			}
			if err != nil {
				http.Error(w, err.Error(), http.StatusInternalServerError)
				return
			}
		}
		w.WriteHeader(http.StatusNoContent)
	})

	cors := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
		if r.Method == http.MethodOptions {
			return
		}
		mux.ServeHTTP(w, r)
	})
	log.Fatal(http.ListenAndServe(os.Getenv("LISTEN_ADDR"), cors))
}
