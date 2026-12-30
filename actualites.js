// À REMPLIR avec vos deux valeurs (jamais la clé sb_secret_)
const URL_SUPABASE = "https://VOTRE-CODE.supabase.co";
const CLE_PUBLIQUE = "sb_publishable_VOTRE_CLE";

(async () => {
  const reponse = await fetch(
    `${URL_SUPABASE}/rest/v1/actualites?select=*&order=cree_le.desc&limit=10`,
    { headers: { apikey: CLE_PUBLIQUE } }
  );
  if (!reponse.ok) return console.error("Actualités :", await reponse.text());
  const liste = await reponse.json();
  if (!liste.length) return;

  const el = (balise, textContent = "") =>
    Object.assign(document.createElement(balise), { textContent });
  const section = el("section");
  section.append(el("h2", "Actualités"));

  for (const a of liste) {
    const carte = el("article");
    carte.style.cssText =
      "border:1px solid rgba(128,128,128,.4);border-radius:10px;padding:1rem;margin:.8rem 0;text-align:left";
    const texte = el("p", a.contenu);
    texte.style.whiteSpace = "pre-line";
    carte.append(
      el("small", `${a.categorie} · ${new Date(a.cree_le).toLocaleDateString("fr-FR")}`),
      el("h3", a.titre),
      texte
    );
    if (a.image_url) {
      const image = el("img");
      Object.assign(image, { src: a.image_url, alt: a.titre });
      image.style.maxWidth = "100%";
      carte.append(image);
    }
    section.append(carte);
  }

  (document.querySelector("#accueil") || document.body).append(section);
})();
