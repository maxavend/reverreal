import { useEffect, useRef, useState } from "react";

export default function ImagePreview() {
  const dialogRef = useRef(null);
  const [image, setImage] = useState(null);

  useEffect(() => {
    const dialog = dialogRef.current;
    const content = document.getElementById("contenido");
    if (typeof dialog.showModal !== "function") return;

    const links = content.querySelectorAll("a[data-preview]");
    links.forEach((link) => link.setAttribute("aria-haspopup", "dialog"));

    function openPreview(event) {
      if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) {
        return;
      }

      const link = event.target.closest("a[data-preview]");
      if (!link) return;

      event.preventDefault();
      dialog.toggleAttribute("data-animate", event.detail > 0);
      const thumbnail = link.querySelector("img");
      setImage({
        src: link.href,
        alt: thumbnail.alt,
        width: Number(thumbnail.getAttribute("width")),
        height: Number(thumbnail.getAttribute("height")),
      });
    }

    content.addEventListener("click", openPreview);
    return () => {
      content.removeEventListener("click", openPreview);
      links.forEach((link) => link.removeAttribute("aria-haspopup"));
    };
  }, []);

  useEffect(() => {
    if (image) dialogRef.current.showModal();
  }, [image]);

  function disableMotion() {
    dialogRef.current.removeAttribute("data-animate");
    dialogRef.current.removeAttribute("data-closing");
  }

  function closePreview(event) {
    if (event.detail === 0) {
      disableMotion();
      return;
    }

    const dialog = dialogRef.current;
    const canAnimate = dialog.hasAttribute("data-animate") && typeof dialog.getAnimations === "function";
    if (!canAnimate || !window.matchMedia("(prefers-reduced-motion: no-preference)").matches) {
      return;
    }

    event.preventDefault();
    if (dialog.hasAttribute("data-closing")) return;

    dialog.setAttribute("data-closing", "");
    const fades = dialog.getAnimations().filter((animation) => animation.transitionProperty === "opacity");
    Promise.allSettled(fades.map((animation) => animation.finished)).then(() => {
      if (!dialog.hasAttribute("data-closing")) return;

      dialog.close();
      dialog.removeAttribute("data-closing");
    });
  }

  return (
    <dialog className="preview" ref={dialogRef} aria-labelledby="preview-title"
      style={image ? { "--image-width": `${image.width}px`, "--image-ratio": image.width / image.height } : undefined}
      onCancel={disableMotion}>
      <div className="preview-header">
        <h2 id="preview-title">Vista ampliada</h2>
        <form method="dialog">
          <button className="preview-close" type="submit" onClick={closePreview}>Cerrar</button>
        </form>
      </div>
      {image ? (
        <img className="preview-image" src={image.src} alt={image.alt} width={image.width} height={image.height} />
      ) : null}
    </dialog>
  );
}
