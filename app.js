
import { supabase } from "./supabase.js";

// ==========================================
// NOVAHUB - AUTHENTICATION SYSTEM
// ==========================================

const form = document.getElementById("auth-form");

const usernameInput = document.getElementById("full-name");
const emailInput = document.getElementById("email");
const passwordInput = document.getElementById("password");
const confirmPasswordInput = document.getElementById("confirm-password");
const phoneInput = document.getElementById("phone");
const countryInput = document.getElementById("country");

const nameField = document.getElementById("name-field");
const phoneField = document.getElementById("phone-field");
const countryField = document.getElementById("country-field");
const confirmPasswordField = document.getElementById("confirm-password-field");

const message = document.getElementById("message");
const submitButton = document.getElementById("submit-button");

const heading = document.getElementById("heading");
const subtitle = document.getElementById("subtitle");
const switchLabel = document.getElementById("switch-label");
const switchButton = document.getElementById("switch-mode");

let isSignUp = false;
let isRedirecting = false;

// ==========================================
// COUNTRY AND CURRENCY SETTINGS
// ==========================================

const countryCurrencies = {
  "Kenya": "KES",
  "Uganda": "UGX",
  "Tanzania": "TZS",
  "Rwanda": "RWF",
  "Burundi": "BIF",
  "Nigeria": "NGN",
  "Ghana": "GHS",
  "South Africa": "ZAR",
  "United States": "USD",
  "United Kingdom": "GBP",
  "Canada": "CAD",
  "India": "INR"
};

function getCurrency(country) {
  return countryCurrencies[country] || null;
}

// ==========================================
// MESSAGE HANDLING
// ==========================================

function showMessage(text, type = "") {
  message.textContent = text;
  message.className = type;
}

// ==========================================
// REDIRECT TO DASHBOARD
// ==========================================

function goToDashboard() {
  if (isRedirecting) return;

  isRedirecting = true;
  window.location.replace("./dashboard.html");
}

// ==========================================
// REGISTRATION CELEBRATION
// ==========================================

function celebrateSuccess() {
  const container = document.createElement("div");

  container.style.position = "fixed";
  container.style.inset = "0";
  container.style.pointerEvents = "none";
  container.style.overflow = "hidden";
  container.style.zIndex = "9999";

  document.body.appendChild(container);

  const style = document.createElement("style");

  style.textContent = `
    @keyframes novaConfetti {
      0% {
        transform: translateY(-15px) rotate(0deg);
        opacity: 1;
      }
      100% {
        transform: translateY(100vh) rotate(720deg);
        opacity: 0;
      }
    }
  `;

  document.head.appendChild(style);

  const particles = ["✦", "✧", "●", "◆"];

  for (let i = 0; i < 55; i++) {
    const particle = document.createElement("span");

    particle.textContent =
      particles[Math.floor(Math.random() * particles.length)];

    particle.style.position = "absolute";
    particle.style.left = Math.random() * 100 + "%";
    particle.style.top = "-20px";
    particle.style.color =
      i % 2 === 0 ? "#00d9ff" : "#2878ff";
    particle.style.fontSize =
      8 + Math.random() * 13 + "px";
    particle.style.animation =
      `novaConfetti ${2 + Math.random() * 2}s ease-out forwards`;
    particle.style.animationDelay =
      Math.random() * 0.8 + "s";

    container.appendChild(particle);
  }

  setTimeout(() => {
    container.remove();
    style.remove();
  }, 5000);
}

// ==========================================
// SWITCH LOGIN / REGISTRATION
// ==========================================

function setMode(signUp) {
  isSignUp = signUp;

  showMessage("");
  form.reset();

  if (isSignUp) {
    heading.textContent = "Create your account.";
    subtitle.textContent =
      "Join NovaHub and discover new opportunities.";

    nameField.classList.remove("hidden");
    phoneField.classList.remove("hidden");
    countryField.classList.remove("hidden");
    confirmPasswordField.classList.remove("hidden");

    usernameInput.required = true;
    phoneInput.required = true;
    countryInput.required = true;
    confirmPasswordInput.required = true;

    passwordInput.autocomplete = "new-password";

    submitButton.textContent = "Create account";
    switchLabel.textContent = "Already have an account?";
    switchButton.textContent = "Sign in";
  } else {
    heading.textContent = "Welcome back.";
    subtitle.textContent =
      "Sign in and continue your journey with NovaHub.";

    nameField.classList.add("hidden");
    phoneField.classList.add("hidden");
    countryField.classList.add("hidden");
    confirmPasswordField.classList.add("hidden");

    usernameInput.required = false;
    phoneInput.required = false;
    countryInput.required = false;
    confirmPasswordInput.required = false;

    passwordInput.autocomplete = "current-password";

    submitButton.textContent = "Sign in";
    switchLabel.textContent = "New to NovaHub?";
    switchButton.textContent = "Create account";
  }
}

switchButton.addEventListener("click", () => {
  setMode(!isSignUp);
});

// ==========================================
// VALIDATION
// ==========================================

function validateRegistration() {
  const username = usernameInput.value.trim();
  const phone = phoneInput.value.trim();
  const country = countryInput.value;
  const password = passwordInput.value;
  const confirmPassword = confirmPasswordInput.value;

  if (username.length < 3 || username.length > 30) {
    return "Username must contain 3–30 characters.";
  }

  if (!/^[a-zA-Z0-9_]+$/.test(username)) {
    return "Username can only contain letters, numbers and underscores.";
  }

  if (!country) {
    return "Please select your country.";
  }

  if (!/^\+?[0-9\s\-()]{7,20}$/.test(phone)) {
    return "Please enter a valid phone number.";
  }

  if (password.length < 8) {
    return "Your password must contain at least 8 characters.";
  }

  if (password !== confirmPassword) {
    return "Your passwords do not match.";
  }

  return null;
}

// ==========================================
// FRIENDLY ERROR MESSAGES
// ==========================================

function friendlyError(error) {
  const text = (error.message || "").toLowerCase();

  if (text.includes("already registered")) {
    return "This email is already registered. Please sign in.";
  }

  if (text.includes("duplicate key") && text.includes("username")) {
    return "That username is already taken. Please choose another.";
  }

  if (text.includes("profiles_phone_unique")) {
    return "This phone number is already registered.";
  }

  if (text.includes("invalid login credentials")) {
    return "Incorrect email or password.";
  }

  if (text.includes("email not confirmed")) {
    return "Please confirm your email address before signing in.";
  }

  if (text.includes("password")) {
    return error.message;
  }

  return error.message || "Something went wrong. Please try again.";
}

// ==========================================
// AUTHENTICATION SUBMISSION
// ==========================================

form.addEventListener("submit", async (event) => {
  event.preventDefault();

  if (isRedirecting) return;

  const email = emailInput.value.trim().toLowerCase();
  const password = passwordInput.value;

  showMessage("");

  if (!email || !password) {
    showMessage("Please enter your email and password.", "error");
    return;
  }

  if (isSignUp) {
    const validationError = validateRegistration();

    if (validationError) {
      showMessage(validationError, "error");
      return;
    }
  }

  submitButton.disabled = true;

  submitButton.textContent = isSignUp
    ? "Creating your account..."
    : "Signing you in...";

  try {
    if (isSignUp) {
      const username = usernameInput.value.trim();
      const phone = phoneInput.value.trim();
      const country = countryInput.value;
      const currency = getCurrency(country);

      const referralCode = new URLSearchParams(
        window.location.search
      ).get("ref");

      const { data, error } = await supabase.auth.signUp({
        email,
        password,
        options: {
          data: {
            username,
            phone,
            country,
            currency,
            referral_code: referralCode || null
          }
        }
      });

      if (error) throw error;

      if (data.session) {
        showMessage(
          "Welcome to NovaHub! Your account has been created successfully.",
          "success"
        );

        celebrateSuccess();

        setTimeout(goToDashboard, 1200);
      } else {
        showMessage(
          "Your account has been created. Please check your email to confirm your account before signing in.",
          "success"
        );
      }

    } else {
      const { data, error } =
        await supabase.auth.signInWithPassword({
          email,
          password
        });

      if (error) throw error;

      if (data.session) {
        showMessage(
          "Welcome back! Opening your dashboard...",
          "success"
        );

        celebrateSuccess();

        setTimeout(goToDashboard, 900);
      }
    }

  } catch (error) {
    console.error("NovaHub authentication error:", error);

    showMessage(
      friendlyError(error),
      "error"
    );

  } finally {
    if (!isRedirecting) {
      submitButton.disabled = false;

      submitButton.textContent = isSignUp
        ? "Create account"
        : "Sign in";
    }
  }
});

// ==========================================
// INITIAL PAGE STATE
// ==========================================

setMode(false);

// ==========================================
// CHECK EXISTING SESSION
// ==========================================

async function checkExistingSession() {
  try {
    const { data, error } = await supabase.auth.getSession();

    if (error) throw error;

    if (data.session) {
      goToDashboard();
    }
  } catch (error) {
    console.error("Session check error:", error);
  }
}

checkExistingSession();
